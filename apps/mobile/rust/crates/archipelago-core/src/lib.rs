//! Archipelago core: shared network/signing/platform-adapter layer.
//!
//! Phase 0 spike: only exposes a tiny surface so we can validate the
//! Flutter <-> Rust bridge on HarmonyOS before adding real connectors.

pub mod bilibili;
pub mod douyin;
pub mod douyin_im;
pub mod douyin_login;
pub mod douyin_sign;
pub mod douyin_ticket;
pub mod douyu;
pub mod huya;

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoreInfo {
    pub name: String,
    pub version: String,
    pub phase: String,
}

/// Returns static build information; used by the Flutter spike screen.
pub fn core_info() -> CoreInfo {
    CoreInfo {
        name: "archipelago-core".to_string(),
        version: env!("CARGO_PKG_VERSION").to_string(),
        phase: "phase-0-spike".to_string(),
    }
}

/// JSON form of core_info for the FFI bridge spike.
pub fn core_info_json() -> String {
    serde_json::to_string(&core_info()).unwrap_or_else(|e| format!("{{\"error\":\"{e}\"}}"))
}

/// Round-trip test for the FFI bridge.
pub fn ping(input: String) -> String {
    format!("pong: {input}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ping_works() {
        assert_eq!(ping("hello".to_string()), "pong: hello");
    }

    #[test]
    fn info_works() {
        let info = core_info();
        assert_eq!(info.name, "archipelago-core");
        assert_eq!(info.phase, "phase-0-spike");
    }
}
