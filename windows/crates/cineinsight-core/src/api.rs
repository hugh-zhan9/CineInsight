use std::sync::{Arc, RwLock};
use std::time::Duration;

use bytes::Bytes;
use reqwest::Method;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use url::Url;

use crate::config::ServerProfile;
use crate::error::ApiError;
use crate::image_cache::{DecodedImage, ImageCache};
use crate::models::*;
use crate::tls::build_http_client;
use crate::vault::CredentialVault;

#[derive(Debug, Deserialize)]
struct ErrorEnvelope {
    #[serde(default)]
    code: String,
    #[serde(default)]
    error: String,
    #[serde(default)]
    message: String,
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum ListEnvelope<T> {
    Direct(Vec<T>),
    Wrapped {
        #[serde(default)]
        items: Option<Vec<T>>,
        #[serde(default)]
        data: Option<Vec<T>>,
        #[serde(default)]
        videos: Option<Vec<T>>,
        #[serde(default)]
        tags: Option<Vec<T>>,
        #[serde(default)]
        people: Option<Vec<T>>,
        #[serde(default)]
        collections: Option<Vec<T>>,
        #[serde(default)]
        scopes: Option<Vec<T>>,
    },
}

impl<T> ListEnvelope<T> {
    fn into_vec(self) -> Vec<T> {
        match self {
            Self::Direct(v) => v,
            Self::Wrapped {
                items,
                data,
                videos,
                tags,
                people,
                collections,
                scopes,
            } => items
                .or(data)
                .or(videos)
                .or(tags)
                .or(people)
                .or(collections)
                .or(scopes)
                .unwrap_or_default(),
        }
    }
}

struct ClientState {
    profile: ServerProfile,
    server_name: String,
    pairing_token: String,
    session_token: String,
    api_client: reqwest::Client,
    stream_client: reqwest::Client,
    is_connected: bool,
    capabilities: ServerCapabilities,
    pin_required: bool,
    token_required: bool,
    last_error: Option<String>,
}

struct ApiClientInner {
    state: RwLock<ClientState>,
    vault: Arc<dyn CredentialVault>,
    image_cache: Arc<ImageCache>,
}

/// Snapshot of connection & auth flags for UI status indicators.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClientStatusSnapshot {
    pub profile: ServerProfile,
    pub server_name: String,
    pub is_connected: bool,
    pub pin_required: bool,
    pub token_required: bool,
    pub capabilities: ServerCapabilities,
    pub last_error: Option<String>,
}

/// Thread-safe, cheaply cloneable async REST client for every `/api/ios/v1/*` endpoint.
/// - Never sends `Origin` or `Sec-Fetch-Site`.
/// - Always sends `Content-Type: application/json; charset=utf-8` on JSON mutations.
/// - Enforces strict leaf-cert SHA-256 pinning when `profile.fingerprint` is configured.
#[derive(Clone)]
pub struct ApiClient {
    inner: Arc<ApiClientInner>,
}

impl ApiClient {
    pub fn new(profile: ServerProfile, vault: Arc<dyn CredentialVault>) -> Result<Self, ApiError> {
        let pairing_token = vault
            .load(&vault.token_account(&profile.id))
            .ok()
            .flatten()
            .unwrap_or_default();
        let session_token = vault
            .load(&vault.session_account(&profile.id))
            .ok()
            .flatten()
            .unwrap_or_default();

        let api_client = build_http_client(&profile.fingerprint, Some(Duration::from_secs(30)))?;
        let stream_client = build_http_client(&profile.fingerprint, None)?;
        let server_name = profile.name.clone();

        Ok(Self {
            inner: Arc::new(ApiClientInner {
                state: RwLock::new(ClientState {
                    profile,
                    server_name,
                    pairing_token,
                    session_token,
                    api_client,
                    stream_client,
                    is_connected: false,
                    capabilities: ServerCapabilities::default(),
                    pin_required: false,
                    token_required: false,
                    last_error: None,
                }),
                vault,
                image_cache: Arc::new(ImageCache::new()),
            }),
        })
    }

    pub fn switch_profile(
        &self,
        new_profile: ServerProfile,
        token_override: Option<&str>,
    ) -> Result<(), ApiError> {
        let api_client = build_http_client(&new_profile.fingerprint, Some(Duration::from_secs(30)))?;
        let stream_client = build_http_client(&new_profile.fingerprint, None)?;

        let pairing_token = if let Some(tok) = token_override {
            let trimmed = tok.trim().to_string();
            if !trimmed.is_empty() {
                let _ = self
                    .inner
                    .vault
                    .save(&self.inner.vault.token_account(&new_profile.id), &trimmed);
            }
            trimmed
        } else {
            self.inner
                .vault
                .load(&self.inner.vault.token_account(&new_profile.id))
                .ok()
                .flatten()
                .unwrap_or_default()
        };

        let session_token = self
            .inner
            .vault
            .load(&self.inner.vault.session_account(&new_profile.id))
            .ok()
            .flatten()
            .unwrap_or_default();

        if let Ok(mut st) = self.inner.state.write() {
            st.server_name = new_profile.name.clone();
            st.profile = new_profile;
            st.pairing_token = pairing_token;
            st.session_token = session_token;
            st.api_client = api_client;
            st.stream_client = stream_client;
            st.is_connected = false;
            st.pin_required = false;
            st.token_required = false;
            st.last_error = None;
        }
        self.inner.image_cache.clear();
        Ok(())
    }

    pub fn update_session_token(&self, token: Option<&str>) {
        let trimmed = token.map(|s| s.trim().to_string()).unwrap_or_default();
        let profile_id = if let Ok(mut st) = self.inner.state.write() {
            st.session_token = trimmed.clone();
            st.profile.id.clone()
        } else {
            return;
        };
        let acct = self.inner.vault.session_account(&profile_id);
        if trimmed.is_empty() {
            let _ = self.inner.vault.delete(&acct);
        } else {
            let _ = self.inner.vault.save(&acct, &trimmed);
        }
    }

    pub fn profile(&self) -> ServerProfile {
        self.inner
            .state
            .read()
            .expect("client state lock")
            .profile
            .clone()
    }

    pub fn status_snapshot(&self) -> ClientStatusSnapshot {
        let st = self.inner.state.read().expect("client state lock");
        ClientStatusSnapshot {
            profile: st.profile.clone(),
            server_name: st.server_name.clone(),
            is_connected: st.is_connected,
            pin_required: st.pin_required,
            token_required: st.token_required,
            capabilities: st.capabilities.clone(),
            last_error: st.last_error.clone(),
        }
    }

    pub fn streaming_client(&self) -> reqwest::Client {
        self.inner
            .state
            .read()
            .expect("client state lock")
            .stream_client
            .clone()
    }

    pub fn image_cache(&self) -> Arc<ImageCache> {
        self.inner.image_cache.clone()
    }

    pub fn auth_headers(&self) -> Vec<(String, String)> {
        let st = self.inner.state.read().expect("client state lock");
        build_auth_headers(&st)
    }

    pub fn needs_media_relay(&self) -> bool {
        let st = self.inner.state.read().expect("client state lock");
        st.profile.use_tls || !st.pairing_token.is_empty() || !st.session_token.is_empty()
    }

    pub fn endpoint_url(&self, path: &str, query: &[(&str, String)]) -> Option<Url> {
        let trimmed = path.trim();
        if trimmed.is_empty() {
            return None;
        }
        let base = self.profile().base_url();
        let full = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
            trimmed.to_string()
        } else if trimmed.starts_with('/') {
            format!("{base}{trimmed}")
        } else {
            format!("{base}/{trimmed}")
        };
        let mut url = Url::parse(&full).ok()?;
        if !query.is_empty() {
            let mut pairs = url.query_pairs_mut();
            for (k, v) in query {
                pairs.append_pair(k, v);
            }
        }
        Some(url)
    }

    pub fn video_media_url(&self, video_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/media/video/{video_id}"), &[])
    }

    pub fn image_media_url(&self, image_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/media/image/{image_id}"), &[])
    }

    pub fn video_thumb_url(&self, video_id: u64, kind: &str) -> Option<Url> {
        self.endpoint_url(
            &format!("/api/ios/v1/thumb/video/{video_id}"),
            &[("kind", kind.to_string())],
        )
    }

    pub fn image_thumb_url(&self, image_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/thumb/image/{image_id}"), &[])
    }

    pub fn person_thumb_url(&self, person_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/thumb/person/{person_id}"), &[])
    }

    pub fn collection_thumb_url(&self, collection_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/thumb/collection/{collection_id}"), &[])
    }

    pub fn chart_thumb_url(&self, douban_id: &str) -> Option<Url> {
        let enc = encode_path_segment(douban_id);
        self.endpoint_url(&format!("/api/ios/v1/thumb/chart/{enc}"), &[])
    }

    pub fn watchlist_thumb_url(&self, entry_id: u64) -> Option<Url> {
        self.endpoint_url(&format!("/api/ios/v1/thumb/watchlist/{entry_id}"), &[])
    }

    pub fn bt_poster_url(&self, token: &str) -> Option<Url> {
        let enc = encode_path_segment(token);
        self.endpoint_url(&format!("/api/ios/v1/bt/poster/{enc}"), &[])
    }

    pub fn video_frame_url(&self, video_id: u64, ms: i64, width: u32) -> Option<Url> {
        self.endpoint_url(
            &format!("/api/ios/v1/videos/{video_id}/frame"),
            &[("ms", ms.max(0).to_string()), ("w", width.to_string())],
        )
    }

    pub async fn load_image(&self, path: &str) -> Option<DecodedImage> {
        let url = self.endpoint_url(path, &[])?;
        let client = self.inner.state.read().ok()?.api_client.clone();
        let headers = self.auth_headers();
        self.inner
            .image_cache
            .get_or_fetch(url.as_str(), &client, &headers)
            .await
    }

    // MARK: - Core HTTP Engine

    async fn perform_raw(
        &self,
        method: Method,
        path: &str,
        query: &[(&str, String)],
        json_body: Option<Vec<u8>>,
        accept: &str,
        timeout: Option<Duration>,
    ) -> Result<Bytes, ApiError> {
        let url = self.endpoint_url(path, query).ok_or(ApiError::InvalidUrl)?;
        let (client, headers, profile) = {
            let st = self.inner.state.read().expect("client state lock");
            (
                st.api_client.clone(),
                build_auth_headers(&st),
                st.profile.clone(),
            )
        };

        let mut req = client.request(method, url).header("Accept", accept);
        if let Some(t) = timeout {
            req = req.timeout(t);
        }
        for (k, v) in headers {
            req = req.header(k, v);
        }
        if let Some(body) = json_body {
            req = req
                .header("Content-Type", "application/json; charset=utf-8")
                .body(body);
        }

        let resp = match req.send().await {
            Ok(r) => r,
            Err(err) => {
                let msg = describe_reqwest_error(&err, &profile);
                if let Ok(mut st) = self.inner.state.write() {
                    st.is_connected = false;
                    st.last_error = Some(msg.clone());
                }
                return Err(ApiError::Network(msg));
            }
        };

        let status = resp.status();
        let retry_after_secs = resp
            .headers()
            .get("retry-after")
            .and_then(|v| v.to_str().ok())
            .and_then(|s| s.trim().parse::<u64>().ok());
        let data = resp
            .bytes()
            .await
            .map_err(|e| ApiError::Network(e.to_string()))?;

        if status.is_success() {
            if let Ok(mut st) = self.inner.state.write() {
                st.is_connected = true;
                st.last_error = None;
            }
            return Ok(data);
        }

        let env = serde_json::from_slice::<ErrorEnvelope>(&data).ok();
        let code = env
            .as_ref()
            .map(|e| {
                if !e.code.is_empty() {
                    e.code.to_ascii_lowercase()
                } else {
                    e.error.to_ascii_lowercase()
                }
            })
            .unwrap_or_default();
        let message = env.map(|e| e.message).unwrap_or_default();

        if status == reqwest::StatusCode::UNAUTHORIZED {
            match code.as_str() {
                "token_required" => {
                    if let Ok(mut st) = self.inner.state.write() {
                        st.token_required = true;
                    }
                    return Err(ApiError::TokenRequired);
                }
                "token_invalid" => {
                    let err = ApiError::HttpStatus {
                        status: status.as_u16(),
                        code,
                        message,
                    };
                    if let Ok(mut st) = self.inner.state.write() {
                        st.token_required = true;
                        st.last_error = Some(err.to_string());
                    }
                    return Err(err);
                }
                "pin_required" => {
                    if let Ok(mut st) = self.inner.state.write() {
                        st.pin_required = true;
                    }
                    return Err(ApiError::PinRequired);
                }
                _ if path == "/api/ios/v1/auth" && !message.is_empty() => {
                    let err = ApiError::HttpStatus {
                        status: status.as_u16(),
                        code,
                        message,
                    };
                    if let Ok(mut st) = self.inner.state.write() {
                        st.pin_required = true;
                        st.last_error = Some(err.to_string());
                    }
                    return Err(err);
                }
                _ => {
                    if let Ok(mut st) = self.inner.state.write() {
                        st.pin_required = true;
                    }
                    return Err(ApiError::PinRequired);
                }
            }
        }
        if status == reqwest::StatusCode::FORBIDDEN && code == "pair_required" {
            if let Ok(mut st) = self.inner.state.write() {
                st.is_connected = false;
            }
            return Err(ApiError::PairRequired);
        }
        if status == reqwest::StatusCode::TOO_MANY_REQUESTS {
            let err = ApiError::RateLimited {
                retry_after_secs,
                message,
            };
            if let Ok(mut st) = self.inner.state.write() {
                st.last_error = Some(err.to_string());
            }
            return Err(err);
        }

        let err = ApiError::HttpStatus {
            status: status.as_u16(),
            code,
            message,
        };
        if let Ok(mut st) = self.inner.state.write() {
            st.last_error = Some(err.to_string());
        }
        Err(err)
    }

    async fn request_json<T: DeserializeOwned>(
        &self,
        method: Method,
        path: &str,
        query: &[(&str, String)],
        body: Option<&impl Serialize>,
        timeout: Option<Duration>,
    ) -> Result<T, ApiError> {
        let encoded = match body {
            Some(b) => Some(
                serde_json::to_vec(b).map_err(|e| ApiError::Serialization(e.to_string()))?,
            ),
            None => None,
        };
        let bytes = self
            .perform_raw(method, path, query, encoded, "application/json", timeout)
            .await?;
        serde_json::from_slice(&bytes).map_err(|e| ApiError::Serialization(e.to_string()))
    }

    async fn request_void(
        &self,
        method: Method,
        path: &str,
        query: &[(&str, String)],
        body: Option<&impl Serialize>,
        timeout: Option<Duration>,
    ) -> Result<(), ApiError> {
        let encoded = match body {
            Some(b) => Some(
                serde_json::to_vec(b).map_err(|e| ApiError::Serialization(e.to_string()))?,
            ),
            None => None,
        };
        let _ = self
            .perform_raw(method, path, query, encoded, "application/json", timeout)
            .await?;
        Ok(())
    }

    // MARK: - 1. Core / Auth / Health

    pub async fn ping(&self) -> Result<PingResponse, ApiError> {
        let resp: PingResponse = self
            .request_json(
                Method::GET,
                "/api/ios/v1/ping",
                &[],
                Option::<&()>::None,
                Some(Duration::from_secs(5)),
            )
            .await?;
        if let Ok(mut st) = self.inner.state.write() {
            st.is_connected = resp.ok;
            st.capabilities = resp.capabilities.clone();
            if !resp.server_name.is_empty() {
                st.server_name = if st.profile.is_local {
                    format!("本机引擎 · {}", resp.server_name)
                } else {
                    resp.server_name.clone()
                };
            }
            st.pin_required = resp.pin_required && !resp.pin_authenticated;
        }
        Ok(resp)
    }

    pub async fn fetch_auth_status(&self) -> Result<AuthStatusResponse, ApiError> {
        let resp: AuthStatusResponse = self
            .request_json(
                Method::GET,
                "/api/ios/v1/auth/status",
                &[],
                Option::<&()>::None,
                Some(Duration::from_secs(5)),
            )
            .await?;
        if let Ok(mut st) = self.inner.state.write() {
            st.is_connected = true;
            st.capabilities = resp.capabilities.clone();
            st.pin_required = resp.pin_required && !resp.authenticated;
            st.token_required = resp.token_required && !resp.authenticated;
            if !resp.server_name.is_empty() {
                st.server_name = if st.profile.is_local {
                    format!("本机引擎 · {}", resp.server_name)
                } else {
                    resp.server_name.clone()
                };
            }
        }
        Ok(resp)
    }

    pub async fn authenticate(
        &self,
        pin: Option<&str>,
        access_token: Option<&str>,
    ) -> Result<AuthResponse, ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            #[serde(skip_serializing_if = "Option::is_none")]
            pin: Option<&'a str>,
            #[serde(skip_serializing_if = "Option::is_none")]
            access_token: Option<&'a str>,
        }
        let resp: AuthResponse = self
            .request_json(
                Method::POST,
                "/api/ios/v1/auth",
                &[],
                Some(&Body { pin, access_token }),
                None,
            )
            .await?;
        if !resp.session_token.is_empty() {
            self.update_session_token(Some(&resp.session_token));
        }
        if let Ok(mut st) = self.inner.state.write() {
            st.pin_required = false;
            st.token_required = false;
            st.is_connected = true;
            if let Some(caps) = &resp.capabilities {
                st.capabilities = caps.clone();
            }
        }
        Ok(resp)
    }

    // MARK: - 2. Home / Library / Photos / Search

    pub async fn fetch_home(&self) -> Result<HomeResponse, ApiError> {
        self.request_json(Method::GET, "/api/ios/v1/home", &[], Option::<&()>::None, None)
            .await
    }

    pub async fn refresh_tonight(
        &self,
        exclude_ids: &[u64],
        limit: u32,
    ) -> Result<Vec<TonightItem>, ApiError> {
        let body = json!({ "exclude_ids": exclude_ids, "limit": limit });
        let resp: TonightRefreshResponse = self
            .request_json(Method::POST, "/api/ios/v1/home/tonight/refresh", &[], Some(&body), None)
            .await?;
        Ok(resp.items)
    }

    pub async fn query_videos(&self, req: &VideoQueryRequest) -> Result<VideoQueryResponse, ApiError> {
        self.request_json(Method::POST, "/api/ios/v1/videos/query", &[], Some(req), None)
            .await
    }

    pub async fn pick_random_video(
        &self,
        req: &RandomVideoRequest,
    ) -> Result<RandomVideoResponse, ApiError> {
        self.request_json(Method::POST, "/api/ios/v1/videos/random", &[], Some(req), None)
            .await
    }

    pub async fn query_images(&self, req: &ImageQueryRequest) -> Result<ImageQueryResponse, ApiError> {
        self.request_json(Method::POST, "/api/ios/v1/images/query", &[], Some(req), None)
            .await
    }

    pub async fn fetch_image_detail(&self, id: u64) -> Result<ImageDetailResponse, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/images/{id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn patch_image(&self, id: u64, patch: &PatchImageRequest) -> Result<(), ApiError> {
        self.request_void(
            Method::PATCH,
            &format!("/api/ios/v1/images/{id}"),
            &[],
            Some(patch),
            None,
        )
        .await
    }

    pub async fn rotate_image(&self, id: u64, degrees: i32) -> Result<ImageRotateResponse, ApiError> {
        let body = json!({ "degrees": degrees });
        let resp: ImageRotateResponse = self
            .request_json(
                Method::POST,
                &format!("/api/ios/v1/images/{id}/rotate"),
                &[],
                Some(&body),
                None,
            )
            .await?;
        self.inner.image_cache.evict_matching(&format!("/image/{id}"));
        Ok(resp)
    }

    pub async fn trash_image(&self, id: u64, delete_file: bool) -> Result<(), ApiError> {
        let body = json!({ "delete_file": delete_file });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/images/{id}/trash"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn add_image_tag(&self, image_id: u64, tag_id: u64) -> Result<(), ApiError> {
        let body = json!({ "tag_id": tag_id });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/images/{image_id}/tags"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn remove_image_tag(&self, image_id: u64, tag_id: u64) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/images/{image_id}/tags/{tag_id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn search_global(&self, query: &str, limit: u32) -> Result<SearchResponse, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/search",
            &[("q", query.to_string()), ("limit", limit.to_string())],
            Option::<&()>::None,
            None,
        )
        .await
    }

    // MARK: - 3. Video Detail / Film Guide / QA / Subtitles / Bookmarks / Tags

    pub async fn fetch_video_detail(&self, id: u64) -> Result<VideoDetailResponse, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn fetch_video_local_info(&self, id: u64) -> Result<VideoLocalInfo, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{id}/local-info"),
            &[],
            Option::<&()>::None,
            Some(Duration::from_secs(5)),
        )
        .await
    }

    pub async fn patch_video(&self, id: u64, patch: &PatchVideoRequest) -> Result<(), ApiError> {
        self.request_void(
            Method::PATCH,
            &format!("/api/ios/v1/videos/{id}"),
            &[],
            Some(patch),
            None,
        )
        .await
    }

    pub async fn report_watch_progress(
        &self,
        video_id: u64,
        position: f64,
        duration: f64,
        completed: bool,
    ) -> Result<(), ApiError> {
        let body = json!({
            "position": position,
            "duration": duration,
            "completed": completed,
            "origin": "resume",
        });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/progress"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn add_video_tag(&self, video_id: u64, tag_id: u64) -> Result<(), ApiError> {
        let body = json!({ "tag_id": tag_id });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/tags"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn remove_video_tag(&self, video_id: u64, tag_id: u64) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/videos/{video_id}/tags/{tag_id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn fetch_video_ai_tags(&self, video_id: u64) -> Result<Vec<AiTagCandidateItem>, ApiError> {
        let env: ListEnvelope<AiTagCandidateItem> = self
            .request_json(
                Method::GET,
                &format!("/api/ios/v1/videos/{video_id}/ai-tags"),
                &[],
                Option::<&()>::None,
                None,
            )
            .await?;
        Ok(env.into_vec())
    }

    pub async fn mutate_video_ai_tags(
        &self,
        video_id: u64,
        action: &str,
        candidate_id: Option<u64>,
    ) -> Result<VideoAiTagMutationResponse, ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            candidate_id: Option<u64>,
        }
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/ai-tags"),
            &[],
            Some(&Body {
                action,
                candidate_id,
            }),
            None,
        )
        .await
    }

    pub async fn add_video_person(&self, video_id: u64, person_id: u64) -> Result<(), ApiError> {
        let body = json!({ "person_id": person_id });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/people"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn remove_video_person(&self, video_id: u64, person_id: u64) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/videos/{video_id}/people/{person_id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn add_video_collection(
        &self,
        video_id: u64,
        collection_id: u64,
    ) -> Result<(), ApiError> {
        let body = json!({ "collection_id": collection_id });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/collections"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn remove_video_collection(
        &self,
        video_id: u64,
        collection_id: u64,
    ) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/videos/{video_id}/collections/{collection_id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn save_bookmark(
        &self,
        video_id: u64,
        req: &SaveBookmarkRequest,
    ) -> Result<VideoBookmark, ApiError> {
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/bookmarks"),
            &[],
            Some(req),
            None,
        )
        .await
    }

    pub async fn delete_bookmark(
        &self,
        video_id: u64,
        bookmark_id: u64,
        revision: u64,
    ) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/videos/{video_id}/bookmarks/{bookmark_id}"),
            &[("revision", revision.to_string())],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn trash_video(
        &self,
        video_id: u64,
        delete_file: bool,
        source_version: &str,
    ) -> Result<(), ApiError> {
        let body = json!({
            "delete_file": delete_file,
            "source_version": source_version,
        });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/trash"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn fetch_similar_videos(
        &self,
        video_id: u64,
        limit: u32,
    ) -> Result<Vec<VideoCard>, ApiError> {
        let resp: SimilarVideosResponse = self
            .request_json(
                Method::GET,
                &format!("/api/ios/v1/videos/{video_id}/similar"),
                &[("limit", limit.to_string())],
                Option::<&()>::None,
                None,
            )
            .await?;
        Ok(resp.videos)
    }

    pub async fn fetch_subtitle_json(
        &self,
        video_id: u64,
        version: Option<&str>,
    ) -> Result<SubtitleJsonResponse, ApiError> {
        let mut q = vec![("format", "json".to_string())];
        if let Some(v) = version.filter(|s| !s.is_empty()) {
            q.push(("version", v.to_string()));
        }
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{video_id}/subtitle"),
            &q,
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn download_raw_srt(&self, video_id: u64) -> Result<Bytes, ApiError> {
        self.perform_raw(
            Method::GET,
            &format!("/api/ios/v1/videos/{video_id}/subtitle"),
            &[("format", "srt".to_string())],
            None,
            "text/plain",
            None,
        )
        .await
    }

    pub async fn fetch_subtitle_generation_status(
        &self,
        video_id: u64,
    ) -> Result<SubtitleGenerationStatus, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{video_id}/subtitle-generate"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn trigger_subtitle_generation(
        &self,
        video_id: u64,
        action: &str,
        source_lang: &str,
    ) -> Result<(), ApiError> {
        let body = json!({ "action": action, "source_lang": source_lang });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/subtitle-generate"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn fetch_content_analysis(
        &self,
        video_id: u64,
    ) -> Result<VideoContentAnalysisPayload, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{video_id}/content-analysis"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn start_content_analysis(
        &self,
        video_id: u64,
        quality_tier: &str,
    ) -> Result<ContentAnalysisActionResponse, ApiError> {
        let body = json!({ "action": "start", "quality_tier": quality_tier });
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/content-analysis"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn resume_content_analysis(
        &self,
        video_id: u64,
        job_id: u64,
        allow_partial: bool,
    ) -> Result<ContentAnalysisActionResponse, ApiError> {
        let body = json!({
            "action": "resume",
            "job_id": job_id,
            "allow_partial": allow_partial,
        });
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/content-analysis"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn cancel_content_analysis(
        &self,
        video_id: u64,
        job_id: u64,
        revision: u64,
    ) -> Result<ContentAnalysisActionResponse, ApiError> {
        let body = json!({
            "action": "cancel",
            "job_id": job_id,
            "revision": revision,
        });
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/content-analysis"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn delete_content_analysis(
        &self,
        video_id: u64,
    ) -> Result<ContentAnalysisActionResponse, ApiError> {
        let body = json!({ "action": "delete" });
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/content-analysis"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn fetch_video_qa_preparation(
        &self,
        video_id: u64,
    ) -> Result<VideoQaPreparation, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/videos/{video_id}/qa"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn ask_video_qa(
        &self,
        video_id: u64,
        question: &str,
        session_id: Option<&str>,
        request_id: &str,
        auto_visual_inspect: bool,
    ) -> Result<VideoQaAnswer, ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            question: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            session_id: Option<&'a str>,
            request_id: &'a str,
            auto_visual_inspect: bool,
        }
        self.request_json(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/qa"),
            &[],
            Some(&Body {
                question,
                session_id: session_id.filter(|s| !s.is_empty()),
                request_id,
                auto_visual_inspect,
            }),
            Some(Duration::from_secs(120)),
        )
        .await
    }

    pub async fn cancel_video_qa(&self, video_id: u64, request_id: &str) -> Result<(), ApiError> {
        let body = json!({ "action": "cancel", "request_id": request_id });
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/videos/{video_id}/qa"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn fetch_tags(&self) -> Result<Vec<MediaTag>, ApiError> {
        let env: ListEnvelope<MediaTag> = self
            .request_json(Method::GET, "/api/ios/v1/tags", &[], Option::<&()>::None, None)
            .await?;
        Ok(env.into_vec())
    }

    pub async fn create_tag(
        &self,
        name: &str,
        color: &str,
        category: &str,
    ) -> Result<MediaTag, ApiError> {
        let body = json!({ "name": name, "color": color, "category": category });
        self.request_json(Method::POST, "/api/ios/v1/tags", &[], Some(&body), None)
            .await
    }

    // MARK: - 4. Explore / Short Feed / People / Collections

    pub async fn open_explore(&self, scope: &str) -> Result<ExploreResult, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/explore/open",
            &[("scope", scope.to_string())],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn fetch_explore_items(
        &self,
        scope: &str,
        count: u32,
        exclude_keys: &[String],
    ) -> Result<ExploreResult, ApiError> {
        let body = json!({
            "scope": scope,
            "count": count,
            "exclude_keys": exclude_keys,
        });
        self.request_json(Method::POST, "/api/ios/v1/explore/items", &[], Some(&body), None)
            .await
    }

    pub async fn update_explore(
        &self,
        scope: &str,
        action: &str,
        item_keys: &[String],
    ) -> Result<ExploreResult, ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            scope: &'a str,
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            item_keys: Option<&'a [String]>,
        }
        self.request_json(
            Method::POST,
            "/api/ios/v1/explore/update",
            &[],
            Some(&Body {
                scope,
                action,
                item_keys: if item_keys.is_empty() {
                    None
                } else {
                    Some(item_keys)
                },
            }),
            None,
        )
        .await
    }

    pub async fn fetch_short_feed_scopes(&self, media: &str) -> Result<Vec<ShortFeedScope>, ApiError> {
        let mut q = Vec::new();
        if !media.is_empty() && media != "all" {
            q.push(("media", media.to_string()));
        }
        let env: ListEnvelope<ShortFeedScope> = self
            .request_json(
                Method::GET,
                "/api/ios/v1/short-feed/scopes",
                &q,
                Option::<&()>::None,
                None,
            )
            .await?;
        Ok(env.into_vec())
    }

    pub async fn fetch_short_feed_next(
        &self,
        scope: &str,
        media: &str,
        exclude: &[String],
    ) -> Result<ShortFeedItem, ApiError> {
        let mut q = Vec::new();
        if !scope.is_empty() {
            q.push(("scope", scope.to_string()));
        }
        if !media.is_empty() && media != "all" {
            q.push(("media", media.to_string()));
        }
        if !exclude.is_empty() {
            q.push(("exclude", exclude.join(",")));
        }
        self.request_json(
            Method::GET,
            "/api/ios/v1/short-feed/next",
            &q,
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn fetch_people(
        &self,
        query: &str,
        sort: &str,
        limit: u32,
    ) -> Result<Vec<PersonItem>, ApiError> {
        let mut q = vec![("limit", limit.to_string())];
        if !query.is_empty() {
            q.push(("q", query.to_string()));
        }
        if !sort.is_empty() {
            q.push(("sort", sort.to_string()));
        }
        let env: ListEnvelope<PersonItem> = self
            .request_json(Method::GET, "/api/ios/v1/people", &q, Option::<&()>::None, None)
            .await?;
        Ok(env.into_vec())
    }

    pub async fn fetch_person_detail(&self, id: u64) -> Result<PersonDetailResponse, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/people/{id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn create_person(
        &self,
        display_name: &str,
        original_name: &str,
    ) -> Result<PersonItem, ApiError> {
        #[derive(Deserialize)]
        struct Resp {
            person: PersonItem,
        }
        let body = json!({
            "display_name": display_name,
            "original_name": original_name,
        });
        let r: Resp = self
            .request_json(Method::POST, "/api/ios/v1/people", &[], Some(&body), None)
            .await?;
        Ok(r.person)
    }

    pub async fn update_person(
        &self,
        id: u64,
        display_name: &str,
        original_name: &str,
    ) -> Result<PersonItem, ApiError> {
        #[derive(Deserialize)]
        struct Resp {
            person: PersonItem,
        }
        let body = json!({
            "display_name": display_name,
            "original_name": original_name,
        });
        let r: Resp = self
            .request_json(
                Method::PATCH,
                &format!("/api/ios/v1/people/{id}"),
                &[],
                Some(&body),
                None,
            )
            .await?;
        Ok(r.person)
    }

    pub async fn fetch_collections(
        &self,
        query: &str,
        limit: u32,
    ) -> Result<Vec<CollectionItem>, ApiError> {
        let mut q = vec![("limit", limit.to_string())];
        if !query.is_empty() {
            q.push(("q", query.to_string()));
        }
        let env: ListEnvelope<CollectionItem> = self
            .request_json(
                Method::GET,
                "/api/ios/v1/collections",
                &q,
                Option::<&()>::None,
                None,
            )
            .await?;
        Ok(env.into_vec())
    }

    pub async fn fetch_collection_detail(
        &self,
        id: u64,
    ) -> Result<CollectionDetailResponse, ApiError> {
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/collections/{id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn create_collection(
        &self,
        name: &str,
        description: &str,
    ) -> Result<CollectionItem, ApiError> {
        #[derive(Deserialize)]
        struct Resp {
            collection: CollectionItem,
        }
        let body = json!({ "name": name, "description": description });
        let r: Resp = self
            .request_json(Method::POST, "/api/ios/v1/collections", &[], Some(&body), None)
            .await?;
        Ok(r.collection)
    }

    pub async fn update_collection(
        &self,
        id: u64,
        name: &str,
        description: &str,
    ) -> Result<CollectionItem, ApiError> {
        #[derive(Deserialize)]
        struct Resp {
            collection: CollectionItem,
        }
        let body = json!({ "name": name, "description": description });
        let r: Resp = self
            .request_json(
                Method::PATCH,
                &format!("/api/ios/v1/collections/{id}"),
                &[],
                Some(&body),
                None,
            )
            .await?;
        Ok(r.collection)
    }

    // MARK: - 5. Discover / Charts / Watchlist / Watched / BT / Downloads

    pub async fn fetch_charts(
        &self,
        year: i32,
        sort: &str,
        page: i32,
        show_marked: bool,
        open_year: bool,
    ) -> Result<MovieChartsResponse, ApiError> {
        let mut q = vec![
            ("year", year.to_string()),
            ("sort", sort.to_string()),
            ("page", page.to_string()),
        ];
        if show_marked {
            q.push(("show_marked", "true".to_string()));
        }
        if open_year {
            q.push(("open", "1".to_string()));
        }
        self.request_json(Method::GET, "/api/ios/v1/charts", &q, Option::<&()>::None, None)
            .await
    }

    pub async fn refresh_charts(&self, year: i32) -> Result<(), ApiError> {
        let body = json!({ "year": year });
        self.request_void(Method::POST, "/api/ios/v1/charts/refresh", &[], Some(&body), None)
            .await
    }

    pub async fn cancel_charts_refresh(&self) -> Result<(), ApiError> {
        self.request_void(
            Method::POST,
            "/api/ios/v1/charts/cancel",
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn mark_chart(&self, douban_id: &str, mark: &str) -> Result<(), ApiError> {
        let body = json!({ "mark": mark });
        let enc = encode_path_segment(douban_id);
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/charts/{enc}/mark"),
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn fetch_watchlist(&self, query: &str) -> Result<WatchlistResponse, ApiError> {
        let mut q = vec![("limit", "100".to_string())];
        if !query.is_empty() {
            q.push(("q", query.to_string()));
        }
        self.request_json(Method::GET, "/api/ios/v1/watchlist", &q, Option::<&()>::None, None)
            .await
    }

    pub async fn create_watchlist(&self, title: &str, kind: &str) -> Result<(), ApiError> {
        let body = json!({ "title": title, "kind": kind });
        self.request_void(Method::POST, "/api/ios/v1/watchlist", &[], Some(&body), None)
            .await
    }

    pub async fn delete_watchlist(&self, id: u64) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/watchlist/{id}"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn retry_watchlist_enrichment(&self, id: u64) -> Result<(), ApiError> {
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/watchlist/{id}/retry"),
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn fetch_watched_movies(&self) -> Result<Vec<WatchedMovieYearGroup>, ApiError> {
        let resp: WatchedMoviesResponse = self
            .request_json(Method::GET, "/api/ios/v1/watched", &[], Option::<&()>::None, None)
            .await?;
        Ok(resp.movies)
    }

    pub async fn fetch_bt_status(&self) -> Result<BtStatusResponse, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/bt/status",
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn search_bt(
        &self,
        query: &str,
        indexer_ids: &[i32],
    ) -> Result<BtSearchResponse, ApiError> {
        let mut q = vec![("q", query.to_string())];
        if !indexer_ids.is_empty() {
            let joined = indexer_ids
                .iter()
                .map(|id| id.to_string())
                .collect::<Vec<_>>()
                .join(",");
            q.push(("indexer_ids", joined));
        }
        self.request_json(
            Method::GET,
            "/api/ios/v1/bt/search",
            &q,
            Option::<&()>::None,
            Some(Duration::from_secs(40)),
        )
        .await
    }

    pub async fn fetch_bt_detail(&self, token: &str) -> Result<BtResourceDetail, ApiError> {
        let enc = encode_path_segment(token);
        self.request_json(
            Method::GET,
            &format!("/api/ios/v1/bt/detail/{enc}"),
            &[],
            Option::<&()>::None,
            Some(Duration::from_secs(30)),
        )
        .await
    }

    pub async fn preview_bt(&self, token: &str) -> Result<Value, ApiError> {
        let body = json!({ "token": token });
        self.request_json(
            Method::POST,
            "/api/ios/v1/bt/preview",
            &[],
            Some(&body),
            Some(Duration::from_secs(30)),
        )
        .await
    }

    pub async fn submit_bt(
        &self,
        token: &str,
        selected_file_indexes: Option<&[i32]>,
    ) -> Result<(), ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            token: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            selected_file_indexes: Option<&'a [i32]>,
        }
        self.request_void(
            Method::POST,
            "/api/ios/v1/bt/submit",
            &[],
            Some(&Body {
                token,
                selected_file_indexes,
            }),
            None,
        )
        .await
    }

    pub async fn control_bt(
        &self,
        task_id: &str,
        action: &str,
        delete_files: bool,
        revision: u64,
    ) -> Result<(), ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            task_id: &'a str,
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            delete_files: Option<bool>,
            #[serde(skip_serializing_if = "Option::is_none")]
            revision: Option<u64>,
        }
        self.request_void(
            Method::POST,
            "/api/ios/v1/bt/control",
            &[],
            Some(&Body {
                task_id,
                action,
                delete_files: if action == "delete" {
                    Some(delete_files)
                } else {
                    None
                },
                revision: if revision > 0 { Some(revision) } else { None },
            }),
            None,
        )
        .await
    }

    pub async fn fetch_downloads(&self) -> Result<DownloadsResponse, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/downloads",
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn browser_download_action(
        &self,
        id: &str,
        action: &str,
        video_id: Option<u64>,
    ) -> Result<(), ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            video_id: Option<u64>,
        }
        let enc = encode_path_segment(id);
        self.request_void(
            Method::POST,
            &format!("/api/ios/v1/downloads/browser/{enc}/action"),
            &[],
            Some(&Body { action, video_id }),
            None,
        )
        .await
    }

    // MARK: - 6. Inbox / Tasks / Trash

    pub async fn fetch_inbox(&self) -> Result<InboxResponse, ApiError> {
        self.request_json(Method::GET, "/api/ios/v1/inbox", &[], Option::<&()>::None, None)
            .await
    }

    pub async fn mutate_inbox_ai_tags(
        &self,
        action: &str,
        candidate_id: Option<u64>,
        candidate_ids: Option<&[u64]>,
    ) -> Result<(), ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            candidate_id: Option<u64>,
            #[serde(skip_serializing_if = "Option::is_none")]
            candidate_ids: Option<&'a [u64]>,
        }
        self.request_void(
            Method::POST,
            "/api/ios/v1/inbox/ai-tags",
            &[],
            Some(&Body {
                action,
                candidate_id,
                candidate_ids,
            }),
            None,
        )
        .await
    }

    pub async fn fetch_tasks(&self) -> Result<TasksResponse, ApiError> {
        self.request_json(Method::GET, "/api/ios/v1/tasks", &[], Option::<&()>::None, None)
            .await
    }

    pub async fn trigger_task_action(
        &self,
        action: &str,
        task_key: Option<&str>,
    ) -> Result<(), ApiError> {
        #[derive(Serialize)]
        struct Body<'a> {
            action: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            task_key: Option<&'a str>,
        }
        self.request_void(
            Method::POST,
            "/api/ios/v1/tasks/action",
            &[],
            Some(&Body {
                action,
                task_key: task_key.filter(|s| !s.is_empty()),
            }),
            None,
        )
        .await
    }

    pub async fn fetch_trash(&self, kind: &str) -> Result<TrashResponse, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/trash",
            &[("kind", kind.to_string()), ("limit", "100".to_string())],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn restore_trash(
        &self,
        kind: &str,
        ids: &[u64],
    ) -> Result<TrashRestoreResponse, ApiError> {
        let body = json!({ "kind": kind, "ids": ids });
        self.request_json(
            Method::POST,
            "/api/ios/v1/trash/restore",
            &[],
            Some(&body),
            None,
        )
        .await
    }

    // MARK: - 7. Settings / AI Probe / Directories / FS Browse / Mobile / Backups

    pub async fn fetch_settings(&self) -> Result<SettingsPayload, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/settings",
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn update_settings_patch(&self, patch: &Value) -> Result<SettingsPayload, ApiError> {
        self.request_json(Method::PUT, "/api/ios/v1/settings", &[], Some(patch), None)
            .await
    }

    pub async fn probe_ai_connection(
        &self,
        slot: &str,
        base_url: &str,
        api_key: &str,
        model: &str,
        check_vision: bool,
    ) -> Result<AiConnectionProbeResult, ApiError> {
        let body = json!({
            "slot": slot,
            "base_url": base_url,
            "api_key": api_key,
            "model": model,
            "check_vision": check_vision,
        });
        self.request_json(
            Method::POST,
            "/api/ios/v1/ai/probe",
            &[],
            Some(&body),
            Some(Duration::from_secs(35)),
        )
        .await
    }

    pub async fn fetch_directories(&self) -> Result<DirectoriesResponse, ApiError> {
        self.request_json(
            Method::GET,
            "/api/ios/v1/directories",
            &[],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn add_directory(
        &self,
        kind: &str,
        path: &str,
        alias: &str,
    ) -> Result<DirectoriesResponse, ApiError> {
        let body = json!({ "kind": kind, "path": path, "alias": alias });
        self.request_json(
            Method::POST,
            "/api/ios/v1/directories",
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn delete_directory(&self, id: u64, kind: &str) -> Result<(), ApiError> {
        self.request_void(
            Method::DELETE,
            &format!("/api/ios/v1/directories/{id}"),
            &[("kind", kind.to_string())],
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn browse_server_filesystem(
        &self,
        path: Option<&str>,
    ) -> Result<FsBrowseResponse, ApiError> {
        let mut q = Vec::new();
        if let Some(p) = path.filter(|s| !s.is_empty()) {
            q.push(("path", p.to_string()));
        }
        self.request_json(
            Method::GET,
            "/api/ios/v1/fs/browse",
            &q,
            Option::<&()>::None,
            None,
        )
        .await
    }

    pub async fn update_mobile_access(
        &self,
        enabled: bool,
        pin: &str,
        clear_pin: bool,
    ) -> Result<IosPairingInfo, ApiError> {
        let body = json!({
            "enabled": enabled,
            "pin": pin,
            "clear_pin": clear_pin,
        });
        self.request_json(
            Method::POST,
            "/api/ios/v1/mobile-access",
            &[],
            Some(&body),
            None,
        )
        .await
    }

    pub async fn create_backup(&self) -> Result<BackupsResponse, ApiError> {
        let body = json!({ "action": "create" });
        self.request_json(
            Method::POST,
            "/api/ios/v1/backups",
            &[],
            Some(&body),
            Some(Duration::from_secs(90)),
        )
        .await
    }
}

fn build_auth_headers(st: &ClientState) -> Vec<(String, String)> {
    let mut headers = Vec::with_capacity(2);
    if !st.pairing_token.is_empty() {
        headers.push(("X-CineInsight-iOS".to_string(), st.pairing_token.clone()));
    }
    if !st.session_token.is_empty() {
        headers.push((
            "X-CineInsight-Session".to_string(),
            st.session_token.clone(),
        ));
    }
    headers
}

fn encode_path_segment(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for byte in raw.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(*byte as char);
            }
            _ => {
                out.push_str(&format!("%{byte:02X}"));
            }
        }
    }
    out
}

fn describe_reqwest_error(err: &reqwest::Error, profile: &ServerProfile) -> String {
    if err.is_timeout() {
        return "连接服务器超时".to_string();
    }
    if err.is_connect() {
        return if profile.is_local {
            "本机引擎未响应（127.0.0.1:18090）".to_string()
        } else {
            format!("无法连接服务器 {}", profile.address_summary())
        };
    }
    let msg = err.to_string();
    if msg.contains("certificate") || msg.contains("BadSignature") || msg.contains("tls") {
        return "TLS 证书校验未通过，请核对证书指纹".to_string();
    }
    msg
}

#[cfg(test)]
mod tests {
    use http_body_util::{BodyExt, Full};
    use hyper::body::Incoming;
    use hyper::server::conn::http1;
    use hyper::service::service_fn;
    use hyper::{Request, Response, StatusCode};
    use hyper_util::rt::TokioIo;
    use tokio::net::TcpListener;

    use super::*;
    use crate::vault::InMemoryVault;

    #[test]
    fn video_card_helpers_match_starveil_rules() {
        let card: VideoCard = serde_json::from_value(json!({
            "id": 9,
            "title": "Blade.Runner.2049.mkv",
            "name": "fallback.mp4",
            "duration": 9800.0,
            "watch_position": 4900.0,
            "width": 3840,
            "height": 2160,
            "size": 10_737_418_240i64,
            "watched": false,
            "resumable": true,
            "tags": [
                {"id": 1, "name": "科幻", "color": "#38BDF8"},
                {"id": 2, "name": "低清", "color": "#999999", "is_auto": true}
            ]
        }))
        .unwrap();

        assert_eq!(card.clean_title(), "Blade.Runner.2049");
        assert_eq!(card.resolution_badge(), "4K");
        assert!(card.is_high_def_badge_worth_showing());
        assert!(card.is_resumable());
        assert!((card.progress_ratio() - 0.5).abs() < 1e-6);
        let display_tags = card.clean_display_tags();
        assert_eq!(display_tags.len(), 1);
        assert_eq!(display_tags[0].name, "科幻");
        assert_eq!(card.formatted_size(), "10.00 GB");
    }

    #[test]
    fn dto_serde_handles_go_null_slices_and_task_progress_objects() {
        let home: HomeResponse = serde_json::from_value(json!({
            "hero": null,
            "continue_watching": null,
            "tonight": null,
            "recently_added": null,
            "favorites": null,
            "active_task_count": 3
        }))
        .unwrap();
        assert!(home.hero.is_none());
        assert!(home.continue_watching.is_empty());
        assert_eq!(home.active_task_count, 3);

        let tasks: TasksResponse = serde_json::from_value(json!({
            "snapshot": {
                "items": [{
                    "key": "ai_tagging",
                    "state": "running",
                    "progress": { "done": 3, "total": 10 },
                    "actions": ["cancel"]
                }]
            }
        }))
        .unwrap();
        assert_eq!(tasks.active_count, 1);
        assert_eq!(tasks.tasks.len(), 1);
        assert_eq!(tasks.tasks[0].name, "AI 视频打标");
        assert!((tasks.tasks[0].progress - 0.3).abs() < 1e-6);
        assert!(tasks.tasks[0].cancellable);

        assert!(WatchlistKindOption::looks_like_av_code("SSIS-123"));
        assert!(WatchlistKindOption::looks_like_av_code("FC2-PPV-1234567"));
        assert!(!WatchlistKindOption::looks_like_av_code("Oppenheimer"));
    }

    #[test]
    fn go_wire_contract_regressions_watchlist_downloads_bt_scene_subtitle_image_filter() {
        // 1. WatchlistResponse with Go map[uint]string origins
        let wl: WatchlistResponse = serde_json::from_value(json!({
            "entries": [{"id": 12, "title": "Dune", "kind": "movie"}],
            "items": [{"id": 12, "title": "Dune", "kind": "movie"}],
            "next_id": 12,
            "origins": {"12": "manual", "13": "chart"},
            "total": 1
        }))
        .unwrap();
        assert_eq!(wl.items.len(), 1);
        assert_eq!(wl.origins.get("12").map(String::as_str), Some("manual"));

        // 2. DownloadsResponse with real Go BrowserDownloadTask (both title & filename, state, bytes_written)
        let dl: DownloadsResponse = serde_json::from_value(json!({
            "bt_tasks": [],
            "browser_tasks": [{
                "id": "dl-1",
                "title": "Demo Title",
                "filename": "demo.mp4",
                "state": "downloading",
                "bytes_written": 1048576,
                "video_id": 7,
                "retryable": true,
                "error": ""
            }]
        }))
        .unwrap();
        assert_eq!(dl.browser_tasks.len(), 1);
        let b = &dl.browser_tasks[0];
        assert_eq!(b.title, "Demo Title");
        assert_eq!(b.filename, "demo.mp4");
        assert_eq!(b.status, "downloading");
        assert_eq!(b.size_bytes, 1048576);
        assert_eq!(b.video_id, 7);
        assert!(b.retryable);

        // 3. BTFileView with path & human-formatted size string
        let f: BtResourceFile = serde_json::from_value(json!({
            "id": "f-0",
            "path": "Movie/Movie.2026.2160p.mkv",
            "size": "14.2 GB",
            "index": 0
        }))
        .unwrap();
        assert_eq!(f.name, "Movie/Movie.2026.2160p.mkv");
        assert_eq!(f.formatted_size(), "14.2 GB");

        // 4. SceneHit with Go title & text
        let hit: SceneHit = serde_json::from_value(json!({
            "video_id": 42,
            "title": "Interstellar",
            "start_ms": 61200,
            "end_ms": 65000,
            "source": "dialogue",
            "score": 0.91,
            "text": "Do not go gentle",
            "context_before": "prev",
            "context_after": "next"
        }))
        .unwrap();
        assert_eq!(hit.video_name, "Interstellar");
        assert_eq!(hit.snippet, "Do not go gentle");
        assert_eq!(hit.context_before, "prev");

        // 5. SubtitleCue with Go start_ms / end_ms
        let sub: SubtitleJsonResponse = serde_json::from_value(json!({
            "status": "ready",
            "cues": [{"start_ms": 1500, "end_ms": 4250, "text": "Hello"}],
            "subtitle_token": "tok",
            "subtitle_fingerprint": "fp"
        }))
        .unwrap();
        assert_eq!(sub.cues.len(), 1);
        assert_eq!(sub.cues[0].start_ms, 1500);
        assert_eq!(sub.cues[0].end_ms, 4250);
        assert!((sub.cues[0].start_seconds() - 1.5).abs() < 1e-6);

        // 6. ImageQueryRequest.filter serializes as JSON object
        let iq = ImageQueryRequest {
            filter: Some(json!({"keyword": "sunset", "favorite_only": true})),
            ..Default::default()
        };
        let encoded = serde_json::to_value(&iq).unwrap();
        assert!(encoded["filter"].is_object());
    }

    #[tokio::test]
    async fn api_client_headers_auth_errors_and_mutations() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let srv = tokio::spawn(async move {
            loop {
                let Ok((stream, _)) = listener.accept().await else {
                    break;
                };
                tokio::spawn(async move {
                    let io = TokioIo::new(stream);
                    let _ = http1::Builder::new()
                        .serve_connection(
                            io,
                            service_fn(|req: Request<Incoming>| async move {
                                // Native client must NEVER send Origin or Sec-Fetch-Site.
                                assert!(req.headers().get("origin").is_none());
                                assert!(req.headers().get("sec-fetch-site").is_none());
                                assert_eq!(
                                    req.headers().get("x-cineinsight-ios").and_then(|v| v.to_str().ok()),
                                    Some("pair-tok-1")
                                );

                                let path = req.uri().path().to_string();
                                let method = req.method().clone();
                                let ct = req
                                    .headers()
                                    .get("content-type")
                                    .and_then(|v| v.to_str().ok())
                                    .unwrap_or("")
                                    .to_string();
                                let sess = req
                                    .headers()
                                    .get("x-cineinsight-session")
                                    .and_then(|v| v.to_str().ok())
                                    .unwrap_or("")
                                    .to_string();
                                let _body = req.into_body().collect().await.unwrap().to_bytes();

                                match (method.as_str(), path.as_str()) {
                                    ("GET", "/api/ios/v1/ping") => Ok::<_, hyper::Error>(
                                        Response::builder()
                                            .status(StatusCode::OK)
                                            .body(Full::new(Bytes::from(
                                                r#"{"ok":true,"server_name":"LabPC","version":"1.0","capabilities":{"bt_enabled":true}}"#,
                                            )))
                                            .unwrap(),
                                    ),
                                    ("POST", "/api/ios/v1/auth") => {
                                        assert!(ct.starts_with("application/json"));
                                        let parsed: Value =
                                            serde_json::from_slice(&_body).unwrap_or_default();
                                        if parsed.get("access_token").and_then(|v| v.as_str())
                                            == Some("wrong-token")
                                        {
                                            return Ok(Response::builder()
                                                .status(StatusCode::UNAUTHORIZED)
                                                .body(Full::new(Bytes::from(
                                                    r#"{"code":"token_invalid","message":"访问令牌不正确"}"#,
                                                )))
                                                .unwrap());
                                        }
                                        if parsed.get("pin").and_then(|v| v.as_str()) == Some("0000")
                                        {
                                            return Ok(Response::builder()
                                                .status(StatusCode::UNAUTHORIZED)
                                                .body(Full::new(Bytes::from(
                                                    r#"{"code":"pin_invalid","message":"PIN 不正确"}"#,
                                                )))
                                                .unwrap());
                                        }
                                        Ok(Response::builder()
                                            .status(StatusCode::OK)
                                            .body(Full::new(Bytes::from(
                                                r#"{"ok":true,"authenticated":true,"session_token":"sess-999"}"#,
                                            )))
                                            .unwrap())
                                    }
                                    ("GET", "/api/ios/v1/home") if sess != "sess-999" => {
                                        Ok(Response::builder()
                                            .status(StatusCode::UNAUTHORIZED)
                                            .body(Full::new(Bytes::from(
                                                r#"{"code":"pin_required","message":"需要 PIN"}"#,
                                            )))
                                            .unwrap())
                                    }
                                    ("GET", "/api/ios/v1/home") => Ok(Response::builder()
                                        .status(StatusCode::OK)
                                        .body(Full::new(Bytes::from(r#"{"active_task_count":2}"#)))
                                        .unwrap()),
                                    ("POST", "/api/ios/v1/videos/1/progress") => {
                                        assert!(ct.starts_with("application/json"));
                                        Ok(Response::builder()
                                            .status(StatusCode::TOO_MANY_REQUESTS)
                                            .header("Retry-After", "45")
                                            .body(Full::new(Bytes::from(
                                                r#"{"code":"token_locked","message":"请求过于频繁"}"#,
                                            )))
                                            .unwrap())
                                    }
                                    _ => Ok(Response::builder()
                                        .status(StatusCode::NOT_FOUND)
                                        .body(Full::new(Bytes::from(
                                            r#"{"code":"not_found","message":"missing"}"#,
                                        )))
                                        .unwrap()),
                                }
                            }),
                        )
                        .await;
                });
            }
        });

        let vault = Arc::new(InMemoryVault::new());
        let profile = ServerProfile {
            id: "mock-1".to_string(),
            name: "Mock".to_string(),
            host: "127.0.0.1".to_string(),
            port: addr.port(),
            use_tls: false,
            fingerprint: String::new(),
            is_local: false,
        };
        vault
            .save(&vault.token_account(&profile.id), "pair-tok-1")
            .unwrap();

        let client = ApiClient::new(profile.clone(), vault.clone()).unwrap();

        // Ping works and updates capabilities
        let ping = client.ping().await.unwrap();
        assert!(ping.ok);
        assert!(ping.capabilities.bt_enabled);
        assert_eq!(client.status_snapshot().server_name, "LabPC");

        // Wrong token must keep token_required (and NOT flip pin_required) while preserving server message.
        let tok_err = client
            .authenticate(None, Some("wrong-token"))
            .await
            .unwrap_err();
        assert_eq!(
            tok_err,
            ApiError::HttpStatus {
                status: 401,
                code: "token_invalid".to_string(),
                message: "访问令牌不正确".to_string(),
            }
        );
        assert!(client.status_snapshot().token_required);
        assert!(!client.status_snapshot().pin_required);

        // Home without session -> PinRequired
        assert_eq!(client.fetch_home().await.unwrap_err(), ApiError::PinRequired);

        // Wrong PIN preserves "PIN 不正确" message on /auth.
        let pin_err = client.authenticate(Some("0000"), None).await.unwrap_err();
        assert_eq!(
            pin_err,
            ApiError::HttpStatus {
                status: 401,
                code: "pin_invalid".to_string(),
                message: "PIN 不正确".to_string(),
            }
        );

        // Auth stores session token in vault and unlocks Home
        let auth = client.authenticate(Some("1234"), None).await.unwrap();
        assert_eq!(auth.session_token, "sess-999");
        assert_eq!(
            vault.load(&vault.session_account(&profile.id)).unwrap().as_deref(),
            Some("sess-999")
        );

        // Concurrent requests exercising read/write locks must never deadlock.
        let mut futs = Vec::new();
        for _ in 0..16 {
            let c = client.clone();
            futs.push(tokio::spawn(async move { c.fetch_home().await }));
        }
        for f in futs {
            let home = tokio::time::timeout(Duration::from_secs(3), f)
                .await
                .expect("concurrent requests must not deadlock")
                .unwrap()
                .unwrap();
            assert_eq!(home.active_task_count, 2);
        }

        // 429 + Retry-After parsing
        let err = client.report_watch_progress(1, 10.0, 100.0, false).await.unwrap_err();
        assert_eq!(
            err,
            ApiError::RateLimited {
                retry_after_secs: Some(45),
                message: "请求过于频繁".to_string(),
            }
        );

        srv.abort();
    }
}
