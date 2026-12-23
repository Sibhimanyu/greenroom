//! The platform-neutral key names of PROTOCOL.md 6.7 and their Windows virtual keys.
//! Modifiers: `command` is Ctrl, so a Mac host's shortcuts do the same thing here.

/// `(virtual key, extended key)`.
pub type Key = (u16, bool);

pub const VK_SHIFT: u16 = 0x10;
pub const VK_CONTROL: u16 = 0x11;
pub const VK_ALT: u16 = 0x12;
pub const VK_ESCAPE: u16 = 0x1B;

/// Names that are one key each. Letters, digits and F1 to F24 are worked out.
const TABLE: &[(&str, u16, bool)] = &[
    ("Return", 0x0D, false),
    ("Escape", VK_ESCAPE, false),
    ("Tab", 0x09, false),
    ("Backspace", 0x08, false),
    ("Delete", 0x2E, true),
    ("Insert", 0x2D, true),
    ("Space", 0x20, false),
    ("ArrowLeft", 0x25, true),
    ("ArrowUp", 0x26, true),
    ("ArrowRight", 0x27, true),
    ("ArrowDown", 0x28, true),
    ("PageUp", 0x21, true),
    ("PageDown", 0x22, true),
    ("End", 0x23, true),
    ("Home", 0x24, true),
    (";", 0xBA, false),
    ("=", 0xBB, false),
    (",", 0xBC, false),
    ("-", 0xBD, false),
    (".", 0xBE, false),
    ("/", 0xBF, false),
    ("`", 0xC0, false),
    ("[", 0xDB, false),
    ("\\", 0xDC, false),
    ("]", 0xDD, false),
    ("'", 0xDE, false),
];

pub fn key(name: &str) -> Option<Key> {
    let bytes = name.as_bytes();
    if let [c] = bytes {
        if c.is_ascii_alphanumeric() {
            return Some((c.to_ascii_uppercase() as u16, false));
        }
        if *c == b' ' {
            return Some((0x20, false));
        }
    }
    if let Some(n) = name.strip_prefix(['F', 'f']).filter(|n| !n.starts_with('0')).and_then(|n| n.parse::<u16>().ok()) {
        return (1..=24).contains(&n).then(|| (0x70 + n - 1, false));
    }
    TABLE.iter().find(|(k, ..)| k.eq_ignore_ascii_case(name)).map(|&(_, vk, extended)| (vk, extended))
}

/// The wire name of a virtual key, `None` for keys the protocol has no name for (modifiers among them).
pub fn name(vk: u16) -> Option<String> {
    match vk {
        0x30..=0x39 | 0x41..=0x5A => Some((vk as u8 as char).to_ascii_lowercase().to_string()),
        0x70..=0x87 => Some(format!("F{}", vk - 0x70 + 1)),
        _ => TABLE.iter().find(|(_, v, _)| *v == vk).map(|(n, ..)| n.to_string()),
    }
}

pub fn modifier(name: &str) -> Option<u16> {
    match name {
        "shift" => Some(VK_SHIFT),
        "control" | "command" => Some(VK_CONTROL),
        "alt" => Some(VK_ALT),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_name_the_protocol_lists_has_a_key() {
        let table = [
            ("a", 0x41), ("Z", 0x5A), ("0", 0x30), ("9", 0x39), ("Return", 0x0D), ("Escape", 0x1B), ("Tab", 0x09),
            ("Backspace", 0x08), ("Delete", 0x2E), ("ArrowLeft", 0x25), ("ArrowRight", 0x27), ("ArrowUp", 0x26),
            ("ArrowDown", 0x28), ("Home", 0x24), ("End", 0x23), ("PageUp", 0x21), ("PageDown", 0x22), ("F1", 0x70),
            ("F12", 0x7B), ("F24", 0x87), ("Space", 0x20), (" ", 0x20), (";", 0xBA), ("=", 0xBB), (",", 0xBC), ("-", 0xBD),
            (".", 0xBE), ("/", 0xBF), ("`", 0xC0), ("[", 0xDB), ("\\", 0xDC), ("]", 0xDD), ("'", 0xDE), ("return", 0x0D),
        ];
        for (n, vk) in table {
            assert_eq!(key(n).map(|k| k.0), Some(vk), "{n}");
        }
        for n in ["F0", "F25", "Hyper", "", "é"] {
            assert_eq!(key(n), None, "{n}");
        }
        assert_eq!(key("f"), Some((0x46, false)));
    }

    #[test]
    fn the_navigation_keys_are_extended() {
        for n in ["Delete", "ArrowUp", "Home", "PageDown"] {
            assert!(key(n).unwrap().1, "{n}");
        }
        assert!(!key("Return").unwrap().1);
    }

    #[test]
    fn names_go_back_and_forth_and_command_is_control() {
        for vk in 0u16..=0xFF {
            if let Some(n) = name(vk) {
                assert_eq!(key(&n).map(|k| k.0), Some(vk), "{n}");
            }
        }
        assert_eq!(modifier("command"), Some(VK_CONTROL));
        assert_eq!(modifier("control"), Some(VK_CONTROL));
        assert_eq!(modifier("alt"), Some(VK_ALT));
        assert_eq!(modifier("shift"), Some(VK_SHIFT));
        assert_eq!(modifier("fn"), None);
        assert_eq!(name(VK_SHIFT), None);
    }
}
