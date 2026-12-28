use std::sync::Arc;
use std::time::Duration;

use futures::StreamExt;
use tokio::sync::{mpsc, watch, Notify};

use crate::api::ApiClient;
use crate::models::{MediaStateEvent, TasksSseEvent};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SseEvent {
    MediaState(MediaStateEvent),
    Tasks(TasksSseEvent),
    Heartbeat,
    AuthRequired,
    Connected,
    Disconnected(String),
}

/// Stateful incremental SSE byte-stream parser handling both `\r\n` and `\n`,
/// `event:`, multi-line `data:` joined by `\n`, and `:` heartbeat comments.
#[derive(Debug, Default)]
pub struct SseParser {
    line_buf: Vec<u8>,
    event_name: String,
    data_lines: Vec<String>,
}

impl SseParser {
    pub fn new() -> Self {
        Self {
            line_buf: Vec::with_capacity(512),
            event_name: String::new(),
            data_lines: Vec::new(),
        }
    }

    pub fn push_chunk(&mut self, chunk: &[u8]) -> Vec<SseEvent> {
        let mut out = Vec::new();
        for &byte in chunk {
            if byte == b'\n' {
                if self.line_buf.last() == Some(&b'\r') {
                    self.line_buf.pop();
                }
                let line = String::from_utf8_lossy(&self.line_buf).into_owned();
                self.line_buf.clear();
                self.process_line(&line, &mut out);
            } else {
                self.line_buf.push(byte);
            }
        }
        out
    }

    pub fn finish(&mut self) -> Vec<SseEvent> {
        let mut out = Vec::new();
        if !self.line_buf.is_empty() {
            if self.line_buf.last() == Some(&b'\r') {
                self.line_buf.pop();
            }
            let line = String::from_utf8_lossy(&self.line_buf).into_owned();
            self.line_buf.clear();
            self.process_line(&line, &mut out);
        }
        self.flush(&mut out);
        out
    }

    fn process_line(&mut self, line: &str, out: &mut Vec<SseEvent>) {
        if line.is_empty() {
            self.flush(out);
            return;
        }
        if line.starts_with(':') {
            out.push(SseEvent::Heartbeat);
            return;
        }
        if let Some((field, rest)) = line.split_once(':') {
            let value = rest.strip_prefix(' ').unwrap_or(rest);
            match field {
                "event" => self.event_name = value.to_string(),
                "data" => self.data_lines.push(value.to_string()),
                _ => {}
            }
        }
    }

    fn flush(&mut self, out: &mut Vec<SseEvent>) {
        if self.data_lines.is_empty() {
            self.event_name.clear();
            return;
        }
        let payload = self.data_lines.join("\n");
        let name = self.event_name.trim().to_ascii_lowercase();
        self.event_name.clear();
        self.data_lines.clear();

        match name.as_str() {
            "media_state" | "media-state-changed" => {
                if let Ok(ev) = serde_json::from_str::<MediaStateEvent>(&payload) {
                    out.push(SseEvent::MediaState(ev));
                }
            }
            "tasks" | "task-state" => {
                if let Ok(ev) = serde_json::from_str::<TasksSseEvent>(&payload) {
                    out.push(SseEvent::Tasks(ev));
                }
            }
            "heartbeat" => {
                out.push(SseEvent::Heartbeat);
            }
            _ => {}
        }
    }
}

/// Lifecycle control handle for a running `SseClient` task.
#[derive(Clone)]
pub struct SseHandle {
    stop_tx: watch::Sender<bool>,
    reconnect_notify: Arc<Notify>,
}

impl SseHandle {
    pub fn stop(&self) {
        let _ = self.stop_tx.send(true);
        self.reconnect_notify.notify_waiters();
    }

    pub fn reconnect(&self) {
        self.reconnect_notify.notify_waiters();
    }
}

/// Long-lived SSE subscriber to `GET /api/ios/v1/events` with 1s..20s exponential backoff
/// (5s backoff + `AuthRequired` on 401/403). Matches `macos/CineInsightMac/Core/SSEService.swift`.
pub struct SseClient;

impl SseClient {
    pub fn start(api: ApiClient) -> (mpsc::Receiver<SseEvent>, SseHandle) {
        let (tx, rx) = mpsc::channel(128);
        let (stop_tx, stop_rx) = watch::channel(false);
        let reconnect_notify = Arc::new(Notify::new());
        let handle = SseHandle {
            stop_tx,
            reconnect_notify: reconnect_notify.clone(),
        };

        tokio::spawn(async move {
            run_sse_loop(api, tx, stop_rx, reconnect_notify).await;
        });

        (rx, handle)
    }
}

async fn run_sse_loop(
    api: ApiClient,
    tx: mpsc::Sender<SseEvent>,
    mut stop_rx: watch::Receiver<bool>,
    reconnect_notify: Arc<Notify>,
) {
    let mut backoff_secs: u64 = 1;

    loop {
        if *stop_rx.borrow() || tx.is_closed() {
            break;
        }

        let Some(url) = api.endpoint_url("/api/ios/v1/events", &[]) else {
            if wait_or_interrupt(&mut stop_rx, &reconnect_notify, Duration::from_secs(backoff_secs))
                .await
            {
                break;
            }
            backoff_secs = (backoff_secs * 2).min(20);
            continue;
        };

        let client = api.streaming_client();
        let headers = api.auth_headers();
        let mut req = client
            .get(url)
            .header("Accept", "text/event-stream")
            .header("Cache-Control", "no-cache");
        for (k, v) in headers {
            req = req.header(k, v);
        }

        let resp_res = tokio::select! {
            biased;
            _ = stop_rx.changed() => break,
            _ = reconnect_notify.notified() => {
                backoff_secs = 1;
                continue;
            }
            res = req.send() => res,
        };

        let mut next_delay = Duration::from_secs(backoff_secs);
        let mut reset_backoff = false;

        match resp_res {
            Ok(resp) => {
                let status = resp.status();
                if status == reqwest::StatusCode::UNAUTHORIZED
                    || status == reqwest::StatusCode::FORBIDDEN
                {
                    let _ = tx.send(SseEvent::AuthRequired).await;
                    next_delay = Duration::from_secs(5);
                } else if status.is_success() {
                    reset_backoff = true;
                    backoff_secs = 1;
                    let _ = tx.send(SseEvent::Connected).await;

                    let mut stream = resp.bytes_stream();
                    let mut parser = SseParser::new();
                    let mut disconnect_reason = String::from("stream closed");
                    let mut reconnecting = false;

                    loop {
                        tokio::select! {
                            biased;
                            _ = stop_rx.changed() => {
                                let _ = tx.send(SseEvent::Disconnected("stopped".to_string())).await;
                                return;
                            }
                            _ = reconnect_notify.notified() => {
                                reconnecting = true;
                                disconnect_reason = "reconnecting".to_string();
                                break;
                            }
                            maybe_chunk = stream.next() => {
                                match maybe_chunk {
                                    Some(Ok(bytes)) => {
                                        for ev in parser.push_chunk(&bytes) {
                                            if tx.send(ev).await.is_err() {
                                                return;
                                            }
                                        }
                                    }
                                    Some(Err(err)) => {
                                        disconnect_reason = err.to_string();
                                        break;
                                    }
                                    None => {
                                        for ev in parser.finish() {
                                            let _ = tx.send(ev).await;
                                        }
                                        break;
                                    }
                                }
                            }
                        }
                    }

                    let _ = tx.send(SseEvent::Disconnected(disconnect_reason)).await;
                    if reconnecting {
                        backoff_secs = 1;
                        continue;
                    }
                    next_delay = Duration::from_secs(1);
                } else {
                    let _ = tx
                        .send(SseEvent::Disconnected(format!("HTTP {}", status.as_u16())))
                        .await;
                }
            }
            Err(err) => {
                let _ = tx.send(SseEvent::Disconnected(err.to_string())).await;
            }
        }

        if wait_or_interrupt(&mut stop_rx, &reconnect_notify, next_delay).await {
            break;
        }
        if reset_backoff {
            backoff_secs = 1;
        } else {
            backoff_secs = (backoff_secs * 2).min(20);
        }
    }
}

async fn wait_or_interrupt(
    stop_rx: &mut watch::Receiver<bool>,
    reconnect_notify: &Notify,
    delay: Duration,
) -> bool {
    tokio::select! {
        biased;
        _ = stop_rx.changed() => true,
        _ = reconnect_notify.notified() => false,
        _ = tokio::time::sleep(delay) => false,
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use bytes::Bytes;
    use http_body_util::Full;
    use hyper::body::Incoming;
    use hyper::service::service_fn;
    use hyper::{Request, Response, StatusCode};
    use hyper_util::rt::TokioIo;
    use tokio::net::TcpListener;

    use super::*;
    use crate::config::ServerProfile;
    use crate::vault::InMemoryVault;

    #[test]
    fn parser_handles_crlf_lf_multiline_data_and_comments() {
        let mut parser = SseParser::new();
        let stream = concat!(
            ": keepalive comment\r\n",
            "event: tasks\r\n",
            "data: {\"active_count\":2,\"running\":[\"scan\",\"ai\"]}\r\n",
            "\r\n",
            "event: media_state\n",
            "data: {\"seq\":7,\n",
            "data: \"kind\":\"video\",\"action\":\"tag\",\"ids\":[10,11]}\n",
            "\n",
            "event: heartbeat\n",
            "data: {\"ts\":\"2026-12-28T00:00:00Z\"}\n",
            "\n"
        );
        // Feed in small fragmented chunks to prove incremental framing works across boundaries.
        let mut events = Vec::new();
        for chunk in stream.as_bytes().chunks(7) {
            events.extend(parser.push_chunk(chunk));
        }
        events.extend(parser.finish());

        assert_eq!(events.len(), 4);
        assert_eq!(events[0], SseEvent::Heartbeat);
        match &events[1] {
            SseEvent::Tasks(t) => {
                assert_eq!(t.active_count, 2);
                assert_eq!(t.running, vec!["scan", "ai"]);
            }
            other => panic!("expected Tasks, got {other:?}"),
        }
        match &events[2] {
            SseEvent::MediaState(m) => {
                assert_eq!(m.seq, 7);
                assert_eq!(m.kind, "video");
                assert_eq!(m.action, "tag");
                assert_eq!(m.ids, vec![10, 11]);
            }
            other => panic!("expected MediaState, got {other:?}"),
        }
        assert_eq!(events[3], SseEvent::Heartbeat);
    }

    #[tokio::test]
    async fn sse_client_streams_from_mock_server_and_stops_cleanly() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let srv = tokio::spawn(async move {
            if let Ok((stream, _)) = listener.accept().await {
                let io = TokioIo::new(stream);
                let _ = hyper::server::conn::http1::Builder::new()
                    .serve_connection(
                        io,
                        service_fn(|req: Request<Incoming>| async move {
                            assert_eq!(req.uri().path(), "/api/ios/v1/events");
                            let payload = concat!(
                                "event: tasks\n",
                                "data: {\"active_count\":1,\"running\":[\"scan_videos\"]}\n\n",
                                "event: media_state\n",
                                "data: {\"seq\":42,\"kind\":\"video\",\"action\":\"progress\",\"ids\":[5]}\n\n"
                            );
                            Ok::<_, hyper::Error>(
                                Response::builder()
                                    .status(StatusCode::OK)
                                    .header("Content-Type", "text/event-stream")
                                    .body(Full::new(Bytes::from(payload)))
                                    .unwrap(),
                            )
                        }),
                    )
                    .await;
            }
        });

        let profile = ServerProfile {
            id: "test-sse".to_string(),
            name: "Test".to_string(),
            host: "127.0.0.1".to_string(),
            port: addr.port(),
            use_tls: false,
            fingerprint: String::new(),
            is_local: true,
        };
        let api = ApiClient::new(profile, Arc::new(InMemoryVault::new())).unwrap();
        let (mut rx, handle) = SseClient::start(api);

        let e1 = tokio::time::timeout(Duration::from_secs(3), rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(e1, SseEvent::Connected);

        let e2 = tokio::time::timeout(Duration::from_secs(3), rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(e2, SseEvent::Tasks(t) if t.active_count == 1));

        let e3 = tokio::time::timeout(Duration::from_secs(3), rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert!(matches!(e3, SseEvent::MediaState(m) if m.seq == 42 && m.ids == vec![5]));

        handle.stop();
        srv.abort();
    }

    #[tokio::test]
    async fn sse_client_emits_auth_required_on_401() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let srv = tokio::spawn(async move {
            if let Ok((stream, _)) = listener.accept().await {
                let io = TokioIo::new(stream);
                let _ = hyper::server::conn::http1::Builder::new()
                    .serve_connection(
                        io,
                        service_fn(|_req: Request<Incoming>| async move {
                            Ok::<_, hyper::Error>(
                                Response::builder()
                                    .status(StatusCode::UNAUTHORIZED)
                                    .body(Full::new(Bytes::from(r#"{"code":"pin_required"}"#)))
                                    .unwrap(),
                            )
                        }),
                    )
                    .await;
            }
        });

        let profile = ServerProfile {
            id: "test-sse-401".to_string(),
            name: "Test".to_string(),
            host: "127.0.0.1".to_string(),
            port: addr.port(),
            use_tls: false,
            fingerprint: String::new(),
            is_local: true,
        };
        let api = ApiClient::new(profile, Arc::new(InMemoryVault::new())).unwrap();
        let (mut rx, handle) = SseClient::start(api);

        let ev = tokio::time::timeout(Duration::from_secs(3), rx.recv())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(ev, SseEvent::AuthRequired);

        handle.stop();
        srv.abort();
    }
}
