//! Framing (PROTOCOL.md section 3, the same as `src/framing.rs`) and the named-pipe link to the service.
//! TODO(helper-core): framing encode/decode + async read/write, the pipe client with reconnect.

/// The service's pipe. The service creates it with an ACL for the signed-in user only.
pub const DEFAULT_PIPE: &str = r"\\.\pipe\greenroomlab-helper";
