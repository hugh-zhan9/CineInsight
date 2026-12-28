use std::collections::HashMap;
use std::num::NonZeroUsize;
use std::sync::Mutex;
use std::time::Duration;

use bytes::Bytes;
use lru::LruCache;
use tokio::sync::broadcast;

pub const DEFAULT_IMAGE_CACHE_MAX_ITEMS: usize = 450;
pub const DEFAULT_IMAGE_CACHE_MAX_BYTES: usize = 220 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecodedImage {
    pub width: u32,
    pub height: u32,
    pub rgba: Bytes,
}

impl DecodedImage {
    pub fn byte_cost(&self) -> usize {
        self.rgba.len().max(1)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ImageCacheStats {
    pub item_count: usize,
    pub total_bytes: usize,
    pub max_items: usize,
    pub max_bytes: usize,
}

struct InFlightEntry {
    generation: u64,
    tx: broadcast::Sender<Option<DecodedImage>>,
}

struct CacheState {
    lru: LruCache<String, DecodedImage>,
    total_bytes: usize,
    max_items: usize,
    max_bytes: usize,
    generation: u64,
    in_flight: HashMap<String, InFlightEntry>,
}

impl CacheState {
    fn new(max_items: usize, max_bytes: usize) -> Self {
        let cap = NonZeroUsize::new(max_items.max(1)).expect("non-zero cache capacity");
        Self {
            lru: LruCache::new(cap),
            total_bytes: 0,
            max_items: max_items.max(1),
            max_bytes: max_bytes.max(1),
            generation: 0,
            in_flight: HashMap::new(),
        }
    }

    fn insert(&mut self, key: String, img: DecodedImage) {
        let cost = img.byte_cost();
        if let Some(prev) = self.lru.pop(&key) {
            self.total_bytes = self.total_bytes.saturating_sub(prev.byte_cost());
        }
        // Single decoded bitmap larger than the whole budget is still returned to caller
        // without thrashing existing cached entries.
        if cost > self.max_bytes {
            return;
        }
        while self.lru.len() >= self.max_items || self.total_bytes + cost > self.max_bytes {
            if let Some((_, evicted)) = self.lru.pop_lru() {
                self.total_bytes = self.total_bytes.saturating_sub(evicted.byte_cost());
            } else {
                break;
            }
        }
        self.lru.put(key, img);
        self.total_bytes += cost;
    }

    fn evict_url(&mut self, url: &str) {
        self.generation = self.generation.wrapping_add(1);
        if let Some(removed) = self.lru.pop(url) {
            self.total_bytes = self.total_bytes.saturating_sub(removed.byte_cost());
        }
        self.in_flight.remove(url);
    }

    fn evict_prefix(&mut self, needle: &str) {
        self.generation = self.generation.wrapping_add(1);
        let keys: Vec<String> = self
            .lru
            .iter()
            .filter(|(k, _)| k.contains(needle))
            .map(|(k, _)| k.clone())
            .collect();
        for k in keys {
            if let Some(removed) = self.lru.pop(&k) {
                self.total_bytes = self.total_bytes.saturating_sub(removed.byte_cost());
            }
        }
        self.in_flight.retain(|k, _| !k.contains(needle));
    }

    fn clear(&mut self) {
        self.generation = self.generation.wrapping_add(1);
        self.lru.clear();
        self.total_bytes = 0;
        self.in_flight.clear();
    }
}

/// Ensures an in-flight entry is always cleaned up even if the leader future is dropped/cancelled
/// mid-fetch, and prevents stale pre-invalidation fetches from writing back or removing newer entries.
struct InFlightGuard<'a> {
    state: &'a Mutex<CacheState>,
    url: String,
    generation: u64,
    completed: bool,
}

impl<'a> InFlightGuard<'a> {
    fn finish(mut self, decoded: Option<DecodedImage>) {
        self.completed = true;
        let tx_opt = if let Ok(mut guard) = self.state.lock() {
            if guard.generation == self.generation {
                if let Some(ref img) = decoded {
                    guard.insert(self.url.clone(), img.clone());
                }
            }
            let should_remove = guard
                .in_flight
                .get(&self.url)
                .map(|entry| entry.generation == self.generation)
                .unwrap_or(false);
            if should_remove {
                guard.in_flight.remove(&self.url).map(|e| e.tx)
            } else {
                None
            }
        } else {
            None
        };
        if let Some(tx) = tx_opt {
            let _ = tx.send(decoded);
        }
    }
}

impl Drop for InFlightGuard<'_> {
    fn drop(&mut self) {
        if self.completed {
            return;
        }
        // Leader was cancelled mid-flight: remove matching in_flight entry so its Sender drops
        // and any waiting subscribers immediately wake with RecvError::Closed -> None.
        if let Ok(mut guard) = self.state.lock() {
            let should_remove = guard
                .in_flight
                .get(&self.url)
                .map(|entry| entry.generation == self.generation)
                .unwrap_or(false);
            if should_remove {
                guard.in_flight.remove(&self.url);
            }
        }
    }
}

/// Thread-safe authenticated decoded RGBA image cache with LRU eviction (item count + byte budget)
/// and cancellation-safe in-flight request deduplication.
/// Matches `macos/CineInsightMac/Core/ImageCache.swift`.
pub struct ImageCache {
    state: Mutex<CacheState>,
}

impl Default for ImageCache {
    fn default() -> Self {
        Self::new()
    }
}

impl ImageCache {
    pub fn new() -> Self {
        Self::with_limits(DEFAULT_IMAGE_CACHE_MAX_ITEMS, DEFAULT_IMAGE_CACHE_MAX_BYTES)
    }

    pub fn with_limits(max_items: usize, max_bytes: usize) -> Self {
        Self {
            state: Mutex::new(CacheState::new(max_items, max_bytes)),
        }
    }

    pub fn get_cached(&self, url: &str) -> Option<DecodedImage> {
        let mut guard = self.state.lock().ok()?;
        guard.lru.get(url).cloned()
    }

    pub fn insert_decoded(&self, url: impl Into<String>, image: DecodedImage) {
        if let Ok(mut guard) = self.state.lock() {
            guard.insert(url.into(), image);
        }
    }

    pub fn clear(&self) {
        if let Ok(mut guard) = self.state.lock() {
            guard.clear();
        }
    }

    pub fn evict_url(&self, url: &str) {
        if let Ok(mut guard) = self.state.lock() {
            guard.evict_url(url);
        }
    }

    pub fn evict_matching(&self, substring: &str) {
        if let Ok(mut guard) = self.state.lock() {
            guard.evict_prefix(substring);
        }
    }

    pub fn stats(&self) -> ImageCacheStats {
        let guard = self.state.lock().expect("image cache mutex poisoned");
        ImageCacheStats {
            item_count: guard.lru.len(),
            total_bytes: guard.total_bytes,
            max_items: guard.max_items,
            max_bytes: guard.max_bytes,
        }
    }

    /// Returns cached decoded RGBA image or fetches & decodes it once across concurrent callers.
    pub async fn get_or_fetch(
        &self,
        url: &str,
        client: &reqwest::Client,
        headers: &[(String, String)],
    ) -> Option<DecodedImage> {
        let leader_or_waiter = {
            let mut guard = self.state.lock().ok()?;
            if let Some(hit) = guard.lru.get(url) {
                return Some(hit.clone());
            }
            if let Some(entry) = guard.in_flight.get(url) {
                Err(entry.tx.subscribe())
            } else {
                let generation = guard.generation;
                let (tx, _) = broadcast::channel(1);
                guard
                    .in_flight
                    .insert(url.to_string(), InFlightEntry { generation, tx });
                Ok(generation)
            }
        };

        let generation = match leader_or_waiter {
            Ok(gen_id) => gen_id,
            Err(mut rx) => return rx.recv().await.ok().flatten(),
        };

        let guard = InFlightGuard {
            state: &self.state,
            url: url.to_string(),
            generation,
            completed: false,
        };
        let decoded = fetch_and_decode(url, client, headers).await;
        guard.finish(decoded.clone());
        decoded
    }
}

async fn fetch_and_decode(
    url: &str,
    client: &reqwest::Client,
    headers: &[(String, String)],
) -> Option<DecodedImage> {
    let mut req = client.get(url).timeout(Duration::from_secs(20));
    for (k, v) in headers {
        req = req.header(k.as_str(), v.as_str());
    }
    let resp = req.send().await.ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let raw = resp.bytes().await.ok()?;
    if raw.is_empty() {
        return None;
    }

    tokio::task::spawn_blocking(move || {
        let dyn_img = image::load_from_memory(&raw).ok()?;
        let rgba = dyn_img.to_rgba8();
        let (width, height) = rgba.dimensions();
        Some(DecodedImage {
            width,
            height,
            rgba: Bytes::from(rgba.into_raw()),
        })
    })
    .await
    .ok()
    .flatten()
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;

    use http_body_util::Full;
    use hyper::body::Incoming;
    use hyper::service::service_fn;
    use hyper::{Request, Response, StatusCode};
    use hyper_util::rt::TokioIo;
    use image::{ImageFormat, Rgba, RgbaImage};
    use tokio::net::TcpListener;
    use tokio::sync::Notify;

    use super::*;

    fn encode_test_png(width: u32, height: u32, pixel: [u8; 4]) -> Vec<u8> {
        let img = RgbaImage::from_pixel(width, height, Rgba(pixel));
        let mut buf = Cursor::new(Vec::new());
        img.write_to(&mut buf, ImageFormat::Png).unwrap();
        buf.into_inner()
    }

    #[test]
    fn lru_evicts_by_item_count_and_byte_budget() {
        // 2x2 RGBA = 16 bytes each. Budget 32 bytes => max 2 images fit.
        let cache = ImageCache::with_limits(10, 32);
        let mk = |fill: u8| DecodedImage {
            width: 2,
            height: 2,
            rgba: Bytes::from(vec![fill; 16]),
        };

        cache.insert_decoded("u1", mk(1));
        cache.insert_decoded("u2", mk(2));
        assert_eq!(cache.stats().item_count, 2);
        assert_eq!(cache.stats().total_bytes, 32);

        // Touch u1 so u2 becomes LRU
        assert!(cache.get_cached("u1").is_some());
        cache.insert_decoded("u3", mk(3));

        assert!(cache.get_cached("u1").is_some());
        assert!(cache.get_cached("u2").is_none());
        assert!(cache.get_cached("u3").is_some());
        assert_eq!(cache.stats().total_bytes, 32);

        cache.evict_url("u1");
        assert_eq!(cache.stats().item_count, 1);
        assert_eq!(cache.stats().total_bytes, 16);

        cache.clear();
        assert_eq!(cache.stats().item_count, 0);
        assert_eq!(cache.stats().total_bytes, 0);
    }

    #[tokio::test]
    async fn deduplicates_concurrent_in_flight_requests_and_sends_auth_headers() {
        let png = Bytes::from(encode_test_png(4, 3, [244, 63, 94, 255]));
        let hits = Arc::new(AtomicUsize::new(0));
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let hits_srv = hits.clone();
        let png_srv = png.clone();
        let srv = tokio::spawn(async move {
            while let Ok((stream, _)) = listener.accept().await {
                let hits_req = hits_srv.clone();
                let png_req = png_srv.clone();
                tokio::spawn(async move {
                    let io = TokioIo::new(stream);
                    let _ = hyper::server::conn::http1::Builder::new()
                        .serve_connection(
                            io,
                            service_fn(move |req: Request<Incoming>| {
                                let hits_inner = hits_req.clone();
                                let png_inner = png_req.clone();
                                async move {
                                    let tok = req
                                        .headers()
                                        .get("X-CineInsight-iOS")
                                        .and_then(|v| v.to_str().ok())
                                        .unwrap_or("");
                                    if tok != "pair-secret" {
                                        return Ok::<_, hyper::Error>(
                                            Response::builder()
                                                .status(StatusCode::FORBIDDEN)
                                                .body(Full::new(Bytes::new()))
                                                .unwrap(),
                                        );
                                    }
                                    hits_inner.fetch_add(1, Ordering::SeqCst);
                                    tokio::time::sleep(Duration::from_millis(40)).await;
                                    Ok(Response::builder()
                                        .status(StatusCode::OK)
                                        .header("Content-Type", "image/png")
                                        .body(Full::new(png_inner))
                                        .unwrap())
                                }
                            }),
                        )
                        .await;
                });
            }
        });

        let cache = Arc::new(ImageCache::new());
        let client = crate::tls::build_http_client("", Some(Duration::from_secs(5))).unwrap();
        let url = format!("http://{addr}/api/ios/v1/thumb/video/42");
        let headers = vec![("X-CineInsight-iOS".to_string(), "pair-secret".to_string())];

        let mut handles = Vec::new();
        for _ in 0..8 {
            let c = cache.clone();
            let cl = client.clone();
            let u = url.clone();
            let h = headers.clone();
            handles.push(tokio::spawn(async move { c.get_or_fetch(&u, &cl, &h).await }));
        }

        for h in handles {
            let img = h.await.unwrap().expect("decoded image");
            assert_eq!(img.width, 4);
            assert_eq!(img.height, 3);
            assert_eq!(img.rgba.len(), 4 * 3 * 4);
            assert_eq!(&img.rgba[0..4], &[244, 63, 94, 255]);
        }

        // All 8 concurrent callers must coalesce into 1 HTTP request!
        assert_eq!(hits.load(Ordering::SeqCst), 1);

        // Subsequent fetch hits cache with 0 additional HTTP requests.
        let cached = cache.get_or_fetch(&url, &client, &headers).await.unwrap();
        assert_eq!(cached.width, 4);
        assert_eq!(hits.load(Ordering::SeqCst), 1);

        srv.abort();
    }

    #[tokio::test]
    async fn cancelling_leader_does_not_hang_waiters_or_poison_in_flight() {
        let png = Bytes::from(encode_test_png(2, 2, [10, 20, 30, 255]));
        let req_count = Arc::new(AtomicUsize::new(0));
        let first_started = Arc::new(Notify::new());
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let rc_srv = req_count.clone();
        let started_srv = first_started.clone();
        let png_srv = png.clone();
        let srv = tokio::spawn(async move {
            while let Ok((stream, _)) = listener.accept().await {
                let rc = rc_srv.clone();
                let started = started_srv.clone();
                let png_req = png_srv.clone();
                tokio::spawn(async move {
                    let io = TokioIo::new(stream);
                    let _ = hyper::server::conn::http1::Builder::new()
                        .serve_connection(
                            io,
                            service_fn(move |_req: Request<Incoming>| {
                                let rc = rc.clone();
                                let started = started.clone();
                                let png_inner = png_req.clone();
                                async move {
                                    let n = rc.fetch_add(1, Ordering::SeqCst);
                                    if n == 0 {
                                        started.notify_waiters();
                                        tokio::time::sleep(Duration::from_secs(5)).await;
                                    }
                                    Ok::<_, hyper::Error>(
                                        Response::builder()
                                            .status(StatusCode::OK)
                                            .header("Content-Type", "image/png")
                                            .body(Full::new(png_inner))
                                            .unwrap(),
                                    )
                                }
                            }),
                        )
                        .await;
                });
            }
        });

        let cache = Arc::new(ImageCache::new());
        let client = crate::tls::build_http_client("", Some(Duration::from_secs(10))).unwrap();
        let url = format!("http://{addr}/api/ios/v1/thumb/video/cancel-test");

        let leader = {
            let c = cache.clone();
            let cl = client.clone();
            let u = url.clone();
            tokio::spawn(async move { c.get_or_fetch(&u, &cl, &[]).await })
        };

        first_started.notified().await;

        let waiter = {
            let c = cache.clone();
            let cl = client.clone();
            let u = url.clone();
            tokio::spawn(async move { c.get_or_fetch(&u, &cl, &[]).await })
        };
        tokio::time::sleep(Duration::from_millis(20)).await;

        // Abort leader mid-fetch; waiter must immediately wake with None instead of hanging.
        leader.abort();
        let _ = leader.await;

        let waiter_res = tokio::time::timeout(Duration::from_secs(1), waiter)
            .await
            .expect("waiter must not hang when leader cancels")
            .unwrap();
        assert!(waiter_res.is_none());

        // Subsequent fetch must succeed cleanly (in_flight entry was cleaned up).
        let retry = tokio::time::timeout(
            Duration::from_secs(2),
            cache.get_or_fetch(&url, &client, &[]),
        )
        .await
        .expect("subsequent fetch must not hang")
        .expect("subsequent fetch succeeds");
        assert_eq!(retry.width, 2);

        srv.abort();
    }

    #[tokio::test]
    async fn clear_during_in_flight_prevents_stale_write_back() {
        let png = Bytes::from(encode_test_png(2, 2, [99, 88, 77, 255]));
        let started = Arc::new(Notify::new());
        let release = Arc::new(Notify::new());
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let started_srv = started.clone();
        let release_srv = release.clone();
        let png_srv = png.clone();
        let srv = tokio::spawn(async move {
            if let Ok((stream, _)) = listener.accept().await {
                let io = TokioIo::new(stream);
                let _ = hyper::server::conn::http1::Builder::new()
                    .serve_connection(
                        io,
                        service_fn(move |_req: Request<Incoming>| {
                            let started = started_srv.clone();
                            let release = release_srv.clone();
                            let png_inner = png_srv.clone();
                            async move {
                                started.notify_waiters();
                                release.notified().await;
                                Ok::<_, hyper::Error>(
                                    Response::builder()
                                        .status(StatusCode::OK)
                                        .header("Content-Type", "image/png")
                                        .body(Full::new(png_inner))
                                        .unwrap(),
                                )
                            }
                        }),
                    )
                    .await;
            }
        });

        let cache = Arc::new(ImageCache::new());
        let client = crate::tls::build_http_client("", Some(Duration::from_secs(5))).unwrap();
        let url = format!("http://{addr}/api/ios/v1/thumb/image/7");

        let c = cache.clone();
        let cl = client.clone();
        let u = url.clone();
        let fetch_task = tokio::spawn(async move { c.get_or_fetch(&u, &cl, &[]).await });

        started.notified().await;
        // Clear/evict while fetch is in-flight (e.g. profile switch or image rotate).
        cache.evict_matching("/image/7");
        release.notify_waiters();

        let _ = fetch_task.await.unwrap();
        // Stale pre-invalidation image must NOT have been inserted into the cache!
        assert!(cache.get_cached(&url).is_none());
        assert_eq!(cache.stats().item_count, 0);

        srv.abort();
    }
}
