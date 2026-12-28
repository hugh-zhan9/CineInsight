#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use cineinsight_core::init_crypto_provider;

fn main() {
    init_crypto_provider();
    let _ = tracing_subscriber::fmt()
        .with_env_filter("info")
        .try_init();
    tracing::info!("CineInsight Windows native client scaffold initialized");
}
