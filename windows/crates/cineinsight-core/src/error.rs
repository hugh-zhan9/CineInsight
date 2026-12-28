use thiserror::Error;

/// Unified error type for CineInsight core HTTP, auth, config, and credential operations.
#[derive(Debug, Clone, Error, PartialEq, Eq)]
pub enum ApiError {
    #[error("无效的服务器地址")]
    InvalidUrl,

    #[error("需要输入访问 PIN 码")]
    PinRequired,

    #[error("需要输入访问令牌（Access Token）")]
    TokenRequired,

    #[error("设备配对令牌无效，请在连接设置中更新")]
    PairRequired,

    #[error("{}", format_http_status(*.status, .code, .message))]
    HttpStatus {
        status: u16,
        code: String,
        message: String,
    },

    #[error("{}", if .0.is_empty() { "网络连接失败".to_string() } else { .0.clone() })]
    Network(String),

    #[error("响应解析失败：{0}")]
    Serialization(String),

    #[error("文件读写失败：{0}")]
    Io(String),

    #[error("配置错误：{0}")]
    Config(String),

    #[error("凭据存储失败：{0}")]
    Vault(String),
}

fn format_http_status(status: u16, code: &str, message: &str) -> String {
    if !message.is_empty() {
        message.to_string()
    } else if !code.is_empty() {
        format!("请求失败（HTTP {status}: {code}）")
    } else {
        format!("服务端错误（HTTP {status}）")
    }
}
