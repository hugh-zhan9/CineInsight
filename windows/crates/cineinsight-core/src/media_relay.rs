use std::fs;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};

use bytes::{Bytes, BytesMut};
use futures::Stream;
use http_body_util::combinators::BoxBody;
use http_body_util::{BodyExt, Empty, Full, StreamBody};
use hyper::body::{Frame, Incoming};
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use rand::RngExt;
use tokio::net::TcpListener;
use tokio::sync::watch;

use crate::api::ApiClient;
use crate::error::ApiError;

const RELAY_CHUNK_BYTES: usize = 65_536;

type RelayBody = BoxBody<Bytes, std::io::Error>;

struct RelayConfig {
    upstream_url: String,
    upstream_headers: Vec<(String, String)>,
    client: reqwest::Client,
    expected_path: String,
}

/// Loopback-only HTTP/1.1 Range relay for remote TLS-pinned or authenticated media streams.
/// Ensures `libmpv` and external players never disable TLS verification and never receive raw
/// pairing/session tokens: all upstream traffic flows through `ApiClient`'s pinned `reqwest::Client`.
pub struct LocalMediaRelay {
    local_url: String,
    route_token: String,
    stop_tx: watch::Sender<bool>,
    server_task: Option<tokio::task::JoinHandle<()>>,
}

impl LocalMediaRelay {
    pub async fn start(
        upstream_url: String,
        upstream_headers: Vec<(String, String)>,
        client: reqwest::Client,
    ) -> Result<Self, ApiError> {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .map_err(|e| ApiError::Io(format!("启动本地媒体中继失败: {e}")))?;
        let port = listener
            .local_addr()
            .map_err(|e| ApiError::Io(e.to_string()))?
            .port();

        let mut token_bytes = [0u8; 16];
        rand::rng().fill(&mut token_bytes);
        let route_token = hex::encode(token_bytes);
        let expected_path = format!("/{route_token}/stream");
        let local_url = format!("http://127.0.0.1:{port}{expected_path}");

        let cfg = Arc::new(RelayConfig {
            upstream_url,
            upstream_headers,
            client,
            expected_path,
        });
        let (stop_tx, mut stop_rx) = watch::channel(false);
        let stop_tx_conn = stop_tx.clone();

        let server_task = tokio::spawn(async move {
            loop {
                let accept_res = tokio::select! {
                    biased;
                    _ = stop_rx.changed() => break,
                    res = listener.accept() => res,
                };
                let Ok((stream, _peer)) = accept_res else {
                    break;
                };
                let cfg_conn = cfg.clone();
                let mut conn_stop = stop_tx_conn.subscribe();
                tokio::spawn(async move {
                    let io = TokioIo::new(stream);
                    let svc = service_fn(move |req: Request<Incoming>| {
                        let cfg_req = cfg_conn.clone();
                        async move { Ok::<_, std::convert::Infallible>(handle_relay_request(req, cfg_req).await) }
                    });
                    let conn = http1::Builder::new().keep_alive(false).serve_connection(io, svc);
                    tokio::pin!(conn);
                    tokio::select! {
                        biased;
                        _ = conn_stop.changed() => {
                            conn.as_mut().graceful_shutdown();
                        }
                        _ = &mut conn => {}
                    }
                });
            }
        });

        Ok(Self {
            local_url,
            route_token,
            stop_tx,
            server_task: Some(server_task),
        })
    }

    pub fn local_url(&self) -> &str {
        &self.local_url
    }

    pub fn route_token(&self) -> &str {
        &self.route_token
    }

    pub fn stop(&mut self) {
        let _ = self.stop_tx.send(true);
        if let Some(task) = self.server_task.take() {
            task.abort();
        }
    }
}

impl Drop for LocalMediaRelay {
    fn drop(&mut self) {
        self.stop();
    }
}

async fn handle_relay_request(
    req: Request<Incoming>,
    cfg: Arc<RelayConfig>,
) -> Response<RelayBody> {
    let method = req.method().clone();
    if (method != Method::GET && method != Method::HEAD) || req.uri().path() != cfg.expected_path {
        return empty_response(StatusCode::FORBIDDEN);
    }

    let reqwest_method = if method == Method::HEAD {
        reqwest::Method::HEAD
    } else {
        reqwest::Method::GET
    };
    let mut upstream_req = cfg.client.request(reqwest_method, &cfg.upstream_url);
    for (k, v) in &cfg.upstream_headers {
        upstream_req = upstream_req.header(k.as_str(), v.as_str());
    }
    if let Some(range_val) = req.headers().get("range").and_then(|v| v.to_str().ok()) {
        if !range_val.trim().is_empty() {
            upstream_req = upstream_req.header("Range", range_val);
        }
    }

    let upstream_resp = match upstream_req.send().await {
        Ok(r) => r,
        Err(_) => return empty_response(StatusCode::BAD_GATEWAY),
    };

    let status = StatusCode::from_u16(upstream_resp.status().as_u16())
        .unwrap_or(StatusCode::BAD_GATEWAY);
    let mut builder = Response::builder().status(status);
    let mut has_accept_ranges = false;
    for header_name in [
        "content-type",
        "content-length",
        "content-range",
        "accept-ranges",
        "etag",
    ] {
        if let Some(val) = upstream_resp.headers().get(header_name) {
            if header_name == "accept-ranges" {
                has_accept_ranges = true;
            }
            if let Ok(v) = val.to_str() {
                if !v.is_empty() {
                    builder = builder.header(header_name, v);
                }
            }
        }
    }
    if !has_accept_ranges {
        builder = builder.header("accept-ranges", "bytes");
    }
    builder = builder.header("connection", "close");

    if method == Method::HEAD {
        return builder
            .body(Empty::new().map_err(|never| match never {}).boxed())
            .unwrap_or_else(|_| empty_response(StatusCode::INTERNAL_SERVER_ERROR));
    }

    let chunked = ChunkedRelayStream::new(upstream_resp.bytes_stream(), RELAY_CHUNK_BYTES);
    let body = StreamBody::new(chunked).boxed();
    builder
        .body(body)
        .unwrap_or_else(|_| empty_response(StatusCode::INTERNAL_SERVER_ERROR))
}

fn empty_response(status: StatusCode) -> Response<RelayBody> {
    Response::builder()
        .status(status)
        .header("content-length", "0")
        .header("connection", "close")
        .body(Full::new(Bytes::new()).map_err(|never| match never {}).boxed())
        .expect("static empty response")
}

/// Re-chunks an upstream `reqwest` byte stream into <= 64 KiB `Frame<Bytes>` chunks.
struct ChunkedRelayStream<S> {
    inner: Pin<Box<S>>,
    buf: BytesMut,
    chunk_size: usize,
    eof: bool,
}

impl<S> ChunkedRelayStream<S> {
    fn new(stream: S, chunk_size: usize) -> Self {
        Self {
            inner: Box::pin(stream),
            buf: BytesMut::with_capacity(chunk_size),
            chunk_size,
            eof: false,
        }
    }
}

impl<S> Stream for ChunkedRelayStream<S>
where
    S: Stream<Item = Result<Bytes, reqwest::Error>>,
{
    type Item = Result<Frame<Bytes>, std::io::Error>;

    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        let chunk_size = self.chunk_size;
        loop {
            if self.buf.len() >= chunk_size {
                let out = self.buf.split_to(chunk_size).freeze();
                return Poll::Ready(Some(Ok(Frame::data(out))));
            }
            if self.eof {
                if !self.buf.is_empty() {
                    let out = self.buf.split().freeze();
                    return Poll::Ready(Some(Ok(Frame::data(out))));
                }
                return Poll::Ready(None);
            }
            match self.inner.as_mut().poll_next(cx) {
                Poll::Ready(Some(Ok(bytes))) => {
                    if !bytes.is_empty() {
                        self.buf.extend_from_slice(&bytes);
                    }
                }
                Poll::Ready(Some(Err(err))) => {
                    self.eof = true;
                    return Poll::Ready(Some(Err(std::io::Error::new(
                        std::io::ErrorKind::BrokenPipe,
                        err.to_string(),
                    ))));
                }
                Poll::Ready(None) => {
                    self.eof = true;
                }
                Poll::Pending => {
                    if !self.buf.is_empty() {
                        let out = self.buf.split().freeze();
                        return Poll::Ready(Some(Ok(Frame::data(out))));
                    }
                    return Poll::Pending;
                }
            }
        }
    }
}

/// RAII temporary `.srt` file downloaded from a remote CineInsight server for `libmpv` `sub-add`.
/// Automatically deleted on drop.
#[derive(Debug)]
pub struct TempSubtitleFile {
    path: PathBuf,
}

impl TempSubtitleFile {
    pub fn write_bytes(video_id: u64, bytes: &[u8]) -> Result<Self, ApiError> {
        let suffix: u64 = rand::random();
        let path = std::env::temp_dir().join(format!("cineinsight-sub-{video_id}-{suffix:016x}.srt"));
        fs::write(&path, bytes).map_err(|e| ApiError::Io(e.to_string()))?;
        Ok(Self { path })
    }

    pub async fn download_for_video(api: &ApiClient, video_id: u64) -> Result<Self, ApiError> {
        let bytes = api.download_raw_srt(video_id).await?;
        Self::write_bytes(video_id, &bytes)
    }

    pub fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for TempSubtitleFile {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn relay_proxies_range_and_head_and_rejects_wrong_path_and_method() {
        let payload: Vec<u8> = (0..150_000usize).map(|i| (i % 251) as u8).collect();
        let payload_bytes = Bytes::from(payload.clone());

        let upstream_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_addr = upstream_listener.local_addr().unwrap();

        let upstream_task = tokio::spawn(async move {
            loop {
                let Ok((stream, _)) = upstream_listener.accept().await else {
                    break;
                };
                let data = payload_bytes.clone();
                tokio::spawn(async move {
                    let io = TokioIo::new(stream);
                    let _ = http1::Builder::new()
                        .serve_connection(
                            io,
                            service_fn(move |req: Request<Incoming>| {
                                let data = data.clone();
                                async move {
                                    // Verify auth header reached upstream
                                    let tok = req
                                        .headers()
                                        .get("X-CineInsight-iOS")
                                        .and_then(|v| v.to_str().ok())
                                        .unwrap_or("");
                                    if tok != "relay-secret" {
                                        return Ok::<_, hyper::Error>(
                                            Response::builder()
                                                .status(StatusCode::UNAUTHORIZED)
                                                .body(Full::new(Bytes::new()))
                                                .unwrap(),
                                        );
                                    }

                                    let total = data.len();
                                    if req.method() == Method::HEAD {
                                        return Ok(Response::builder()
                                            .status(StatusCode::OK)
                                            .header("Content-Type", "video/mp4")
                                            .header("Content-Length", total.to_string())
                                            .header("Accept-Ranges", "bytes")
                                            .header("ETag", "\"v1\"")
                                            .body(Full::new(Bytes::new()))
                                            .unwrap());
                                    }

                                    if let Some(range) =
                                        req.headers().get("range").and_then(|v| v.to_str().ok())
                                    {
                                        if let Some(spec) = range.strip_prefix("bytes=") {
                                            let parts: Vec<&str> = spec.split('-').collect();
                                            let start: usize = parts[0].parse().unwrap_or(0);
                                            let end: usize = parts
                                                .get(1)
                                                .and_then(|s| s.parse().ok())
                                                .unwrap_or(total - 1)
                                                .min(total - 1);
                                            if start >= total || start > end {
                                                return Ok(Response::builder()
                                                    .status(StatusCode::RANGE_NOT_SATISFIABLE)
                                                    .header("Content-Range", format!("bytes */{total}"))
                                                    .body(Full::new(Bytes::new()))
                                                    .unwrap());
                                            }
                                            let slice = data.slice(start..=end);
                                            return Ok(Response::builder()
                                                .status(StatusCode::PARTIAL_CONTENT)
                                                .header("Content-Type", "video/mp4")
                                                .header("Content-Length", slice.len().to_string())
                                                .header(
                                                    "Content-Range",
                                                    format!("bytes {start}-{end}/{total}"),
                                                )
                                                .header("Accept-Ranges", "bytes")
                                                .body(Full::new(slice))
                                                .unwrap());
                                        }
                                    }

                                    Ok(Response::builder()
                                        .status(StatusCode::OK)
                                        .header("Content-Type", "video/mp4")
                                        .header("Content-Length", total.to_string())
                                        .header("Accept-Ranges", "bytes")
                                        .body(Full::new(data))
                                        .unwrap())
                                }
                            }),
                        )
                        .await;
                });
            }
        });

        let client = crate::tls::build_http_client("", None).unwrap();
        let upstream_url = format!("http://{upstream_addr}/api/ios/v1/media/video/7");
        let headers = vec![("X-CineInsight-iOS".to_string(), "relay-secret".to_string())];

        let mut relay = LocalMediaRelay::start(upstream_url, headers, client.clone())
            .await
            .unwrap();
        assert_eq!(relay.route_token().len(), 32);

        // 1. Wrong path -> 403
        let wrong_path_url = relay.local_url().replace("/stream", "/other");
        let r_forbid = client.get(&wrong_path_url).send().await.unwrap();
        assert_eq!(r_forbid.status(), StatusCode::FORBIDDEN);

        // 2. Wrong method (POST) -> 403
        let r_post = client.post(relay.local_url()).send().await.unwrap();
        assert_eq!(r_post.status(), StatusCode::FORBIDDEN);

        // 3. HEAD -> 200 with Content-Length & ETag, empty body
        let r_head = client.head(relay.local_url()).send().await.unwrap();
        assert_eq!(r_head.status(), StatusCode::OK);
        assert_eq!(
            r_head.headers().get("content-length").unwrap(),
            &payload.len().to_string()
        );
        assert_eq!(r_head.headers().get("etag").unwrap(), "\"v1\"");

        // 4. Range GET -> 206 Partial Content with exact bytes
        let r_range = client
            .get(relay.local_url())
            .header("Range", "bytes=1000-75000")
            .send()
            .await
            .unwrap();
        assert_eq!(r_range.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            r_range.headers().get("content-range").unwrap(),
            "bytes 1000-75000/150000"
        );
        let got_range = r_range.bytes().await.unwrap();
        assert_eq!(got_range.as_ref(), &payload[1000..=75000]);

        // 5. Out-of-bounds Range -> 416 propagation
        let r_416 = client
            .get(relay.local_url())
            .header("Range", "bytes=999999-1000000")
            .send()
            .await
            .unwrap();
        assert_eq!(r_416.status(), StatusCode::RANGE_NOT_SATISFIABLE);

        // 6. Full GET -> exact 150KB payload across multiple 64 KiB chunks
        let r_full = client.get(relay.local_url()).send().await.unwrap();
        assert_eq!(r_full.status(), StatusCode::OK);
        let got_full = r_full.bytes().await.unwrap();
        assert_eq!(got_full.as_ref(), payload.as_slice());

        relay.stop();
        upstream_task.abort();
    }

    #[tokio::test]
    async fn relay_returns_502_when_upstream_unreachable() {
        // Reserve and immediately drop a port so connecting to it fails cleanly.
        let dead_port = {
            let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
            l.local_addr().unwrap().port()
        };
        let client = crate::tls::build_http_client("", None).unwrap();
        let mut relay = LocalMediaRelay::start(
            format!("http://127.0.0.1:{dead_port}/api/ios/v1/media/video/1"),
            vec![],
            client.clone(),
        )
        .await
        .unwrap();

        let resp = client.get(relay.local_url()).send().await.unwrap();
        assert_eq!(resp.status(), StatusCode::BAD_GATEWAY);
        relay.stop();
    }

    #[test]
    fn temp_subtitle_file_cleans_up_on_drop() {
        let path = {
            let tmp = TempSubtitleFile::write_bytes(99, b"1\n00:00:01,000 --> 00:00:02,000\nHi\n")
                .unwrap();
            let p = tmp.path().to_path_buf();
            assert!(p.exists());
            p
        };
        assert!(!path.exists());
    }
}
