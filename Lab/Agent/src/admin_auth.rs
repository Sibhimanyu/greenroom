//! "An administrator's password", for joining and leaving a lab from the set-up window (PROTOCOL.md 14).
//!
//! The helper is an ordinary user's program and is not believed. It only makes an empty macOS authorisation in the
//! person's session and hands the service its 32-byte external form. The service (root) then asks macOS for Lab's own
//! right on that authorisation: macOS shows its password box to the person, checks the name and password itself, and
//! tells the service yes or no. No password ever reaches Lab, the helper or the service.
//!
//! The right is written again before every use: any user may add a right that is not in the database yet, so one
//! that is there proves nothing. Only root changes an existing one.

/// `AuthorizationExternalForm`.
pub const EXTERNAL_FORM: usize = 32;

pub const RIGHT: &str = "com.sibhimanyu.greenroom.lab.agent.membership";

/// What the password is asked for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AdminAction {
    Join,
    Leave,
}

impl AdminAction {
    /// The words in macOS's password box. `lab` has been through `lab::clean_name`.
    pub fn prompt(self, lab: &str) -> String {
        match self {
            AdminAction::Join => format!("Greenroom Lab wants to add this laptop to {lab}."),
            AdminAction::Leave => format!("Greenroom Lab wants to remove this laptop from {lab}."),
        }
    }
}

/// Says whether an administrator allowed this. Blocks while macOS waits for the password.
pub trait Authorize: Send + Sync + std::fmt::Debug {
    fn allow(&self, form: &[u8; EXTERNAL_FORM], action: AdminAction, lab: &str) -> bool;
}

/// macOS itself. Anything else (another system, a service that is not root) allows nothing.
#[derive(Debug, Default)]
pub struct SystemAuthorizer;

impl Authorize for SystemAuthorizer {
    #[cfg(target_os = "macos")]
    fn allow(&self, form: &[u8; EXTERNAL_FORM], action: AdminAction, lab: &str) -> bool {
        // SAFETY: geteuid has no preconditions.
        if unsafe { libc::geteuid() } != 0 {
            return false;
        }
        mac::define(RIGHT) && mac::obtain(form, RIGHT, &action.prompt(lab), true)
    }

    #[cfg(not(target_os = "macos"))]
    fn allow(&self, _: &[u8; EXTERNAL_FORM], _: AdminAction, _: &str) -> bool {
        false
    }
}

/// The external form as the helper sends it: 64 hex digits.
pub fn external_form(hex_text: &str) -> Option<[u8; EXTERNAL_FORM]> {
    hex::decode(hex_text).ok()?.try_into().ok()
}

#[cfg(target_os = "macos")]
mod mac {
    use std::ffi::{c_char, c_void, CString};

    use core_foundation::base::{CFType, TCFType};
    use core_foundation::boolean::CFBoolean;
    use core_foundation::dictionary::{CFDictionary, CFDictionaryRef};
    use core_foundation::number::CFNumber;
    use core_foundation::string::{CFString, CFStringRef};

    type Authorization = *mut c_void;

    #[repr(C)]
    struct Item {
        name: *const c_char,
        value_length: usize,
        value: *mut c_void,
        flags: u32,
    }

    #[repr(C)]
    struct ItemSet {
        count: u32,
        items: *mut Item,
    }

    const INTERACTION_ALLOWED: u32 = 1;
    const EXTEND_RIGHTS: u32 = 2;
    const DESTROY_RIGHTS: u32 = 8;

    #[link(name = "Security", kind = "framework")]
    extern "C" {
        fn AuthorizationCreate(rights: *const ItemSet, environment: *const ItemSet, flags: u32, authorization: *mut Authorization) -> i32;
        fn AuthorizationCreateFromExternalForm(form: *const [u8; super::EXTERNAL_FORM], authorization: *mut Authorization) -> i32;
        fn AuthorizationCopyRights(authorization: Authorization, rights: *const ItemSet, environment: *const ItemSet, flags: u32, granted: *mut *mut ItemSet) -> i32;
        fn AuthorizationFree(authorization: Authorization, flags: u32) -> i32;
        fn AuthorizationRightSet(authorization: Authorization, right: *const c_char, definition: CFDictionaryRef, description: CFStringRef, bundle: *const c_void, table: CFStringRef) -> i32;
    }

    /// A member of `admin` types a name and password, every time: nothing is shared or remembered, and being root
    /// (the service) or the session's owner is not enough.
    pub(super) fn definition() -> CFDictionary<CFString, CFType> {
        let text = |k: &'static str, v: &str| (CFString::from_static_string(k), CFString::new(v).as_CFType());
        let flag = |k: &'static str, v: bool| (CFString::from_static_string(k), if v { CFBoolean::true_value() } else { CFBoolean::false_value() }.as_CFType());
        let number = |k: &'static str, v: i32| (CFString::from_static_string(k), CFNumber::from(v).as_CFType());
        CFDictionary::from_CFType_pairs(&[
            text("class", "user"),
            text("group", "admin"),
            flag("authenticate-user", true),
            flag("allow-root", false),
            flag("session-owner", false),
            flag("shared", false),
            number("timeout", 0),
            number("tries", 3),
            number("version", 1),
        ])
    }

    /// Writes the right. Only root may change one that is there, so a failure means no.
    pub(super) fn define(right: &str) -> bool {
        let Ok(name) = CString::new(right) else { return false };
        let mut auth: Authorization = std::ptr::null_mut();
        // SAFETY: no rights and no environment asked for; `auth` is freed below.
        if unsafe { AuthorizationCreate(std::ptr::null(), std::ptr::null(), 0, &mut auth) } != 0 {
            return false;
        }
        let dictionary = definition();
        let description = CFString::from_static_string("Add this laptop to a lab, or remove it.");
        // SAFETY: every pointer is alive for the call; no bundle or strings table.
        let done = unsafe { AuthorizationRightSet(auth, name.as_ptr(), dictionary.as_concrete_TypeRef(), description.as_concrete_TypeRef(), std::ptr::null(), std::ptr::null()) } == 0;
        // SAFETY: made above.
        unsafe { AuthorizationFree(auth, 0) };
        done
    }

    /// Asks macOS for `right` on the person's authorisation. `interaction`: whether the password box may be shown.
    pub(super) fn obtain(form: &[u8; super::EXTERNAL_FORM], right: &str, prompt: &str, interaction: bool) -> bool {
        let Ok(name) = CString::new(right) else { return false };
        let mut auth: Authorization = std::ptr::null_mut();
        // SAFETY: a 32-byte form; `auth` is freed below.
        if unsafe { AuthorizationCreateFromExternalForm(form, &mut auth) } != 0 {
            return false;
        }
        let mut wanted = Item { name: name.as_ptr(), value_length: 0, value: std::ptr::null_mut(), flags: 0 };
        let mut words = prompt.as_bytes().to_vec();
        let mut said = Item { name: c"prompt".as_ptr(), value_length: words.len(), value: words.as_mut_ptr().cast(), flags: 0 };
        let rights = ItemSet { count: 1, items: &mut wanted };
        let environment = ItemSet { count: 1, items: &mut said };
        let flags = EXTEND_RIGHTS | if interaction { INTERACTION_ALLOWED } else { 0 };
        // SAFETY: both sets and what they point to outlive the call; the granted rights are not asked for.
        let status = unsafe { AuthorizationCopyRights(auth, &rights, &environment, flags, std::ptr::null_mut()) };
        // The credential goes with it: the next time asks again.
        // SAFETY: made above.
        unsafe { AuthorizationFree(auth, DESTROY_RIGHTS) };
        status == 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_prompt_says_what_and_where() {
        assert_eq!(AdminAction::Join.prompt("Northside Lab"), "Greenroom Lab wants to add this laptop to Northside Lab.");
        assert_eq!(AdminAction::Leave.prompt("Northside Lab"), "Greenroom Lab wants to remove this laptop from Northside Lab.");
    }

    #[test]
    fn an_external_form_is_64_hex_digits_and_nothing_else() {
        assert_eq!(external_form(&"ab".repeat(32)), Some([0xab; 32]));
        for bad in ["", "abcd", &"ab".repeat(31), &"ab".repeat(33), &"zz".repeat(32)] {
            assert_eq!(external_form(bad), None, "{bad}");
        }
    }

    /// The tests do not run as root, so nothing is written, asked or shown.
    #[test]
    fn a_service_that_is_not_root_allows_nothing() {
        // SAFETY: geteuid has no preconditions.
        #[cfg(unix)]
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        assert!(!SystemAuthorizer.allow(&[0; 32], AdminAction::Join, "Northside Lab"));
        assert!(!SystemAuthorizer.allow(&[7; 32], AdminAction::Leave, "Northside Lab"));
    }

    /// No password box can appear: interaction is not allowed.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_made_up_authorisation_gets_nothing() {
        assert!(!mac::obtain(&[0; 32], "com.sibhimanyu.greenroom.lab.test.never", "", false));
        assert!(!mac::obtain(&[0x5a; 32], "com.sibhimanyu.greenroom.lab.test.never", "", false));
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn the_right_needs_an_administrator_every_time() {
        use core_foundation::base::TCFType;
        use core_foundation::string::CFString;
        let d = mac::definition();
        let of = |k: &'static str| format!("{:?}", *d.find(CFString::from_static_string(k)).expect(k));
        assert!(of("group").contains("admin") && of("class").contains("user"));
        for (key, value) in [("allow-root", "false"), ("shared", "false"), ("session-owner", "false"), ("authenticate-user", "true")] {
            assert!(of(key).contains(value), "{key}: {}", of(key));
        }
        assert!(d.find(CFString::from_static_string("timeout")).is_some());
        assert!(d.find(CFString::from_static_string("mechanisms")).is_none());
        let _ = d.as_concrete_TypeRef();
    }
}
