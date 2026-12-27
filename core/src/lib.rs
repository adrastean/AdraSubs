uniffi::setup_scaffolding!();

mod automation;
mod torrent;

#[uniffi::export]
pub fn engine_greeting() -> String {
    "SubForge Rust Çekirdeği Aktif (UniFFI OK)".to_string()
}

#[uniffi::export]
pub fn engine_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}
