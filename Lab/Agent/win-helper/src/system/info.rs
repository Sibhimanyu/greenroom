//! `device.info` (PROTOCOL.md 6.15): every field is optional, each message is the whole picture.

use serde_json::{json, Map, Value};

/// Windows 11 still calls itself "Windows 10" in `ProductName`; the build number tells them apart.
pub fn os_version(product_name: Option<&str>, display_version: Option<&str>, build: Option<u32>) -> Option<String> {
    let name = match build {
        Some(b) if b >= 22000 && !product_name.is_some_and(|p| p.contains("Server")) => "Windows 11".to_string(),
        _ => {
            // "Windows 10 Pro" -> "Windows 10".
            let p = product_name?;
            let words: Vec<&str> = p.split_whitespace().take(if p.contains("Server") { 3 } else { 2 }).collect();
            words.join(" ")
        }
    };
    Some(match display_version.filter(|v| !v.is_empty()) {
        Some(v) => format!("{name} {v}"),
        None => name,
    })
}

/// "Dell Inc. XPS 13 9340". Boards that were never filled in say nothing.
pub fn model_name(manufacturer: Option<&str>, product: Option<&str>) -> Option<String> {
    let real = |s: &&str| {
        let l = s.trim().to_ascii_lowercase();
        !l.is_empty() && !["system manufacturer", "system product name", "to be filled by o.e.m.", "default string"].contains(&l.as_str())
    };
    let manufacturer = manufacturer.filter(real).map(str::trim);
    let product = product.filter(real).map(str::trim);
    match (manufacturer, product) {
        (Some(m), Some(p)) if p.to_ascii_lowercase().starts_with(&m.to_ascii_lowercase()) => Some(p.to_string()),
        (Some(m), Some(p)) => Some(format!("{m} {p}")),
        (m, p) => p.or(m).map(str::to_string),
    }
}

/// CPU names come padded with runs of spaces.
pub fn chip_name(raw: &str) -> Option<String> {
    let tidy = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    (!tidy.is_empty()).then_some(tidy)
}

/// `GetSystemPowerStatus`: (percent, charging, on AC). Nothing for a PC with no battery.
pub fn battery(ac_line: u8, flags: u8, percent: u8) -> (Option<u32>, Option<bool>, Option<bool>) {
    let on_ac = match ac_line {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    };
    if flags == 255 || flags & 128 != 0 || percent > 100 {
        return (None, None, on_ac);
    }
    (Some(percent as u32), Some(flags & 8 != 0), on_ac)
}

#[derive(Debug, Clone, PartialEq)]
pub struct Display {
    pub id: u32,
    pub pixel_width: u32,
    pub pixel_height: u32,
    pub scale: f64,
    pub main: bool,
    pub builtin: bool,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Info {
    pub model_name: Option<String>,
    pub chip: Option<String>,
    pub memory_bytes: Option<u64>,
    pub os_version: Option<String>,
    pub disk_free_bytes: Option<u64>,
    pub disk_total_bytes: Option<u64>,
    pub battery_percent: Option<u32>,
    pub charging: Option<bool>,
    pub on_ac: Option<bool>,
    pub displays: Vec<Display>,
    pub screen_locked: Option<bool>,
    pub appearance: Option<String>,
    pub keep_awake: bool,
    pub input_volume: Option<f64>,
}

impl Info {
    pub fn message(&self) -> Value {
        let mut m = Map::new();
        m.insert("type".into(), json!("device.info"));
        let mut put = |key: &str, value: Value| {
            if !value.is_null() {
                m.insert(key.into(), value);
            }
        };
        put("model_name", json!(self.model_name));
        put("chip", json!(self.chip));
        put("memory_bytes", json!(self.memory_bytes));
        put("os_version", json!(self.os_version));
        put("disk_free_bytes", json!(self.disk_free_bytes));
        put("disk_total_bytes", json!(self.disk_total_bytes));
        put("battery_percent", json!(self.battery_percent));
        put("charging", json!(self.charging));
        put("on_ac", json!(self.on_ac));
        if !self.displays.is_empty() {
            let list: Vec<Value> = self
                .displays
                .iter()
                .map(|d| {
                    let scale = if d.scale > 0.0 { d.scale } else { 1.0 };
                    json!({"id":d.id,"width":(d.pixel_width as f64 / scale).round() as u32,"height":(d.pixel_height as f64 / scale).round() as u32,
                           "pixel_width":d.pixel_width,"pixel_height":d.pixel_height,"scale":scale,"main":d.main,"builtin":d.builtin})
                })
                .collect();
            put("displays", Value::Array(list));
            put("captured_display", json!(self.displays.iter().find(|d| d.main).map(|d| d.id)));
        }
        put("screen_locked", json!(self.screen_locked));
        put("appearance", json!(self.appearance));
        put("keep_awake", json!(self.keep_awake));
        put("input_volume", json!(self.input_volume));
        Value::Object(m)
    }
}

/// Free space creeps: only a real move (500 MB) is sent.
pub fn changed(last: Option<&Info>, new: &Info) -> bool {
    let Some(last) = last else { return true };
    let (mut a, mut b) = (last.clone(), new.clone());
    if let (Some(x), Some(y)) = (a.disk_free_bytes, b.disk_free_bytes) {
        if x.abs_diff(y) < 500_000_000 {
            a.disk_free_bytes = None;
            b.disk_free_bytes = None;
        }
    }
    a != b
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_names_itself_by_build() {
        assert_eq!(os_version(Some("Windows 10 Pro"), Some("23H2"), Some(22631)).as_deref(), Some("Windows 11 23H2"));
        assert_eq!(os_version(Some("Windows 10 Home"), Some("22H2"), Some(19045)).as_deref(), Some("Windows 10 22H2"));
        assert_eq!(os_version(None, None, Some(26100)).as_deref(), Some("Windows 11"));
        assert_eq!(os_version(Some("Windows Server 2025 Datacenter"), Some("24H2"), Some(26100)).as_deref(), Some("Windows Server 2025 24H2"));
        assert_eq!(os_version(None, None, None), None);
    }

    #[test]
    fn models_chips_and_batteries() {
        assert_eq!(model_name(Some("Dell Inc."), Some("XPS 13 9340")).as_deref(), Some("Dell Inc. XPS 13 9340"));
        assert_eq!(model_name(Some("LENOVO"), Some("Lenovo Yoga 7")).as_deref(), Some("Lenovo Yoga 7"));
        assert_eq!(model_name(Some("System manufacturer"), Some("System Product Name")), None);
        assert_eq!(chip_name("  Intel(R)  Core(TM) i7 CPU   ").as_deref(), Some("Intel(R) Core(TM) i7 CPU"));
        assert_eq!(battery(1, 8, 80), (Some(80), Some(true), Some(true)));
        assert_eq!(battery(1, 128, 255), (None, None, Some(true)));
    }

    #[test]
    fn the_message_has_only_what_is_known_and_ignores_disk_wobble() {
        let mut i = Info { os_version: Some("Windows 11 23H2".into()), disk_free_bytes: Some(100_000_000_000), ..Info::default() };
        i.displays = vec![Display { id: 1, pixel_width: 2880, pixel_height: 1800, scale: 2.0, main: true, builtin: true }];
        let m = i.message();
        assert_eq!(m["displays"][0]["width"], 1440);
        assert_eq!(m["captured_display"], 1);
        assert!(m.get("model_name").is_none() && m.get("battery_percent").is_none());
        let mut j = i.clone();
        j.disk_free_bytes = Some(100_100_000_000);
        assert!(!changed(Some(&i), &j));
        j.disk_free_bytes = Some(101_000_000_000);
        assert!(changed(Some(&i), &j));
    }
}
