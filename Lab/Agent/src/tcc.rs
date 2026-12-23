//! Clearing the session helper's old privacy entry (PROTOCOL.md 6.19). macOS keeps an entry tied to the build it was
//! made for: after an update it can look switched on without counting, and macOS offers its prompt only once. The
//! helper asks for a reset before it asks the tester again.

use crate::protocol::Permissions;

/// `PRODUCT_BUNDLE_IDENTIFIER` in helper/project.yml. Fixed here: the helper cannot name another app.
pub const HELPER_BUNDLE_ID: &str = "com.sibhimanyu.greenroom.lab.agent.helper";

/// `tccutil`'s name for a permission that needs a switch in System Settings. Camera and microphone are not reset.
pub fn service_name(permission: &str) -> Option<&'static str> {
    match permission {
        "screen" => Some("ScreenCapture"),
        "accessibility" => Some("Accessibility"),
        "input" => Some("ListenEvent"),
        _ => None,
    }
}

/// Only for a permission the helper has reported as missing; never a granted one, never before it has reported.
pub fn may_reset(permission: &str, reported: Option<Permissions>) -> bool {
    let Some(p) = reported else { return false };
    match permission {
        "screen" => !p.screen,
        "accessibility" => !p.accessibility,
        "input" => !p.input,
        _ => false,
    }
}

#[cfg(target_os = "macos")]
pub fn reset(permission: &str) -> Result<(), String> {
    let service = service_name(permission).ok_or("unknown permission")?;
    let out = std::process::Command::new("/usr/bin/tccutil").args(["reset", service, HELPER_BUNDLE_ID]).output().map_err(|e| e.to_string())?;
    if out.status.success() { Ok(()) } else { Err(format!("tccutil {}: {}", out.status, String::from_utf8_lossy(&out.stderr).trim())) }
}

#[cfg(not(target_os = "macos"))]
pub fn reset(_permission: &str) -> Result<(), String> {
    Err("only macOS has these permissions".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_three_switch_permissions_have_a_tccutil_name() {
        assert_eq!(service_name("accessibility"), Some("Accessibility"));
        assert_eq!(service_name("input"), Some("ListenEvent"));
        assert_eq!(service_name("screen"), Some("ScreenCapture"));
        for other in ["camera", "mic", "All", ""] {
            assert_eq!(service_name(other), None);
        }
    }

    #[test]
    fn a_granted_or_unreported_permission_is_never_reset() {
        let p = Permissions { screen: true, camera: false, mic: false, accessibility: false, input: true };
        assert!(may_reset("accessibility", Some(p)));
        assert!(!may_reset("screen", Some(p)));
        assert!(!may_reset("input", Some(p)));
        assert!(!may_reset("camera", Some(p)));
        assert!(!may_reset("accessibility", None));
    }
}
