//! The last gate before anything about a website leaves this Mac (PROTOCOL.md 6.23). Every event is rebuilt from the
//! fields the contract names, with the types it names; anything else is dropped. Every address is cleaned here: user
//! info goes, query values and path parts that look like tokens become 6 hex of SHA-256(salt + value), and a fragment
//! stays only when it is a route (`#/...`).

use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

const MAX_URL: usize = 2000;
pub const MAX_LAYOUT: usize = 400;

fn hash6(salt: &str, value: &str) -> String {
    let digest = Sha256::new().chain_update(salt.as_bytes()).chain_update(value.as_bytes()).finalize();
    hex::encode(&digest[..3])
}

pub fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let (mut out, mut i) = (Vec::with_capacity(b.len()), 0);
    while i < b.len() {
        let pair = (b[i] == b'%').then(|| b.get(i + 1..i + 3)).flatten();
        match pair.and_then(|h| std::str::from_utf8(h).ok()).and_then(|h| u8::from_str_radix(h, 16).ok()) {
            Some(v) => {
                out.push(v);
                i += 3;
            }
            None => {
                out.push(b[i]);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Whether a part of an address looks like an identifier of a person or a secret, not a word. Wrongly hashing a
/// word only makes it unreadable; wrongly keeping a token gives it away, so this leans to hashing.
fn token_like(part: &str) -> bool {
    let s = percent_decode(part);
    let n = s.chars().count();
    let digits = s.chars().filter(char::is_ascii_digit).count();
    let lower = s.chars().any(|c| c.is_ascii_lowercase());
    let upper = s.chars().any(|c| c.is_ascii_uppercase());
    if s.contains('@') || n > 64 {
        return true;
    }
    if digits >= 6 && s.chars().all(|c| c.is_ascii_digit() || "+-() .".contains(c)) {
        return true; // order, account and phone numbers (a date like 2024-01-31 too)
    }
    let hexish: String = s.chars().filter(|c| *c != '-').collect();
    if hexish.len() >= 12 && digits > 0 && hexish.chars().all(|c| c.is_ascii_hexdigit()) {
        return true; // hex ids and UUIDs
    }
    if n >= 16 && digits > 0 && lower && upper {
        return true; // base64-like
    }
    s.split(['-', '_', '.', '~', ' ', ',', ':', '=', '+']).any(|word| {
        let kinds: Vec<bool> = word.chars().filter(|c| c.is_ascii_alphanumeric()).map(|c| c.is_ascii_digit()).collect();
        let switches = kinds.windows(2).filter(|w| w[0] != w[1]).count();
        let mixed = kinds.contains(&true) && kinds.contains(&false);
        (word.len() >= 8 && switches >= 4) || (word.len() >= 16 && mixed) || word.len() >= 32
    })
}

fn part(salt: &str, s: &str) -> String {
    if token_like(s) {
        hash6(salt, s)
    } else {
        s.to_string()
    }
}

/// `path?query`, each part cleaned.
fn path_and_query(s: &str, salt: &str) -> String {
    let (path, query) = match s.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (s, None),
    };
    let mut out = path
        .split('/')
        .map(|segment| {
            // Path parameters (`;jsessionid=...`) are values like any other.
            let mut pieces = segment.split(';');
            let mut s = part(salt, pieces.next().unwrap_or(""));
            for p in pieces {
                s.push(';');
                s.push_str(&pair(p, salt));
            }
            s
        })
        .collect::<Vec<_>>()
        .join("/");
    if let Some(q) = query {
        out.push('?');
        out.push_str(&q.split('&').map(|p| pair(p, salt)).collect::<Vec<_>>().join("&"));
    }
    out
}

fn pair(p: &str, salt: &str) -> String {
    match p.split_once('=') {
        Some((k, "")) => format!("{}=", part(salt, k)),
        Some((k, v)) => format!("{}={}", part(salt, k), hash6(salt, v)),
        None => part(salt, p),
    }
}

fn scheme_of(s: &str) -> Option<&str> {
    let (scheme, _) = s.split_once(':')?;
    let ok = scheme.starts_with(|c: char| c.is_ascii_alphabetic()) && scheme.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c));
    ok.then_some(scheme)
}

/// An address as it may be written down. Relative addresses (an `href` as the page has it) stay relative.
pub fn url(raw: &str, salt: &str) -> String {
    let raw: String = raw.chars().filter(|c| !c.is_control()).take(MAX_URL * 4).collect();
    let raw = raw.trim();
    let (raw, fragment) = match raw.split_once('#') {
        Some((a, f)) => (a, Some(f)),
        None => (raw, None),
    };
    let mut prefix = String::new();
    let mut rest = raw.to_string();
    let mut keep_query = true;
    if let Some(scheme) = scheme_of(raw) {
        let after = &raw[scheme.len() + 1..];
        let scheme = scheme.to_ascii_lowercase();
        match scheme.as_str() {
            "http" | "https" => {}
            "chrome" | "chrome-extension" => keep_query = false,
            "about" => return format!("about:{}", after.split(['?', '/']).next().unwrap_or("").chars().take(20).collect::<String>()),
            // `data:`, `file:`, `mailto:`, `javascript:` and the rest carry content, not a place.
            _ => return format!("{scheme}:"),
        }
        rest = after.replace('\\', "/");
        if !rest.starts_with("//") {
            return format!("{scheme}:");
        }
        prefix = format!("{scheme}:");
    }
    if let Some(after) = rest.strip_prefix("//") {
        let end = after.find(['/', '?']).unwrap_or(after.len());
        let host = after[..end].rsplit('@').next().unwrap_or("").to_ascii_lowercase();
        prefix.push_str("//");
        prefix.push_str(&host);
        rest = after[end..].to_string();
    }
    if !keep_query {
        rest.truncate(rest.find('?').unwrap_or(rest.len()));
    }
    let mut out = prefix + &path_and_query(&rest, salt);
    if let Some(route) = fragment.filter(|f| keep_query && f.starts_with('/')) {
        out.push('#');
        out.push_str(&path_and_query(route, salt));
    }
    out.chars().take(MAX_URL).collect()
}

/// The host (and port) of an address, without user info.
pub fn host(raw: &str) -> String {
    let after = raw.split_once("://").map(|x| x.1).unwrap_or("");
    let end = after.find(['/', '?', '#']).unwrap_or(after.len());
    after[..end].rsplit('@').next().unwrap_or("").to_ascii_lowercase().chars().take(255).collect()
}

fn text(v: &Value, max: usize) -> Option<Value> {
    let s: String = v.as_str()?.chars().filter(|c| !c.is_control()).take(max).collect();
    Some(Value::String(s))
}

/// A name of a kind (an error class, a resource type): letters, digits and `_ : . -` only.
fn word(v: &Value) -> Option<Value> {
    let s = v.as_str()?;
    let ok = !s.is_empty() && s.len() <= 60 && s.chars().all(|c| c.is_ascii_alphanumeric() || "_:.- ".contains(c));
    ok.then(|| v.clone())
}

fn number(v: &Value) -> Option<Value> {
    v.as_f64().filter(|n| n.is_finite()).map(|_| v.clone())
}

fn flag(v: &Value) -> Option<Value> {
    v.is_boolean().then(|| v.clone())
}

fn numbers(n: usize) -> impl Fn(&Value) -> Option<Value> {
    move |v| {
        let a = v.as_array()?;
        (a.len() == n && a.iter().all(|x| number(x).is_some())).then(|| v.clone())
    }
}

fn one_of(v: &Value, allowed: &[&str]) -> Option<Value> {
    allowed.contains(&v.as_str()?).then(|| v.clone())
}

fn take(from: &Value, to: &mut Map<String, Value>, key: &str, check: impl Fn(&Value) -> Option<Value>) {
    if let Some(v) = from.get(key).and_then(check) {
        to.insert(key.into(), v);
    }
}

const MASK: &str = "…";

/// Words a page shows may name a person: email addresses, and runs of six or more digits (phone, card and account
/// numbers, spaces, dashes and dots between them allowed), become `…`. Dates, times, year ranges and amounts stay.
pub fn mask(s: &str) -> String {
    mask_numbers(&mask_emails(s))
}

fn mask_emails(s: &str) -> String {
    let c: Vec<char> = s.chars().collect();
    let local = |x: char| x.is_alphanumeric() || "._%+-".contains(x);
    let domain = |x: char| x.is_alphanumeric() || ".-".contains(x);
    let (mut out, mut copied) = (String::new(), 0);
    for at in 0..c.len() {
        if c[at] != '@' || at < copied || !c.get(at + 1).is_some_and(|x| x.is_alphanumeric()) {
            continue;
        }
        let mut start = at;
        while start > copied && local(c[start - 1]) {
            start -= 1;
        }
        if start == at {
            continue;
        }
        let mut end = at + 1;
        while end < c.len() && domain(c[end]) {
            end += 1;
        }
        while c[end - 1] == '.' {
            end -= 1;
        }
        out.extend(&c[copied..start]);
        out.push_str(MASK);
        copied = end;
    }
    out.extend(&c[copied..]);
    out
}

/// Digits together: where they are in the text.
type Group = (usize, usize);

fn separator(x: char) -> bool {
    x.is_whitespace() || "-.\u{2010}\u{2011}\u{2012}\u{2013}".contains(x)
}

/// Whether three groups joined by one dash or dot read as a date.
fn date(c: &[char], g: &[Group]) -> bool {
    let joint = |a: Group, b: Group| (b.0 == a.1 + 1 && "-.\u{2013}".contains(c[a.1])).then(|| c[a.1]);
    let (Some(x), Some(y)) = (joint(g[0], g[1]), joint(g[1], g[2])) else { return false };
    let n = |g: Group| c[g.0..g.1].iter().collect::<String>().parse::<u32>().unwrap_or(u32::MAX);
    let len = |g: Group| g.1 - g.0;
    let year = |g: Group| len(g) == 4 && (1900..=2100).contains(&n(g));
    let part = |g: Group, max: u32| len(g) <= 2 && (1..=max).contains(&n(g));
    x == y
        && ((year(g[0]) && part(g[1], 12) && part(g[2], 31))
            || (year(g[2]) && ((part(g[0], 31) && part(g[1], 12)) || (part(g[0], 12) && part(g[1], 31)))))
}

/// An amount of money: after a currency sign or word, or with one or two decimals.
fn amount(c: &[char], groups: &[Group]) -> bool {
    let before: String = c[..groups[0].0].iter().rev().skip_while(|x| x.is_whitespace()).take(3).collect::<Vec<_>>().into_iter().rev().collect();
    let currency = before.ends_with(['₹', '$', '€', '£', '¥']) || ["Rs", "Rs.", "INR", "USD", "EUR", "GBP"].iter().any(|w| before.ends_with(w));
    let decimal = groups.len() == 2 && groups[1].0 == groups[0].1 + 1 && c[groups[0].1] == '.' && groups[1].1 - groups[1].0 <= 2;
    currency || decimal
}

fn mask_numbers(s: &str) -> String {
    let c: Vec<char> = s.chars().collect();
    // Runs: groups of digits with nothing but separators between them.
    let mut runs: Vec<Vec<Group>> = Vec::new();
    let mut i = 0;
    while i < c.len() {
        if !c[i].is_ascii_digit() {
            i += 1;
            continue;
        }
        let start = i;
        while i < c.len() && c[i].is_ascii_digit() {
            i += 1;
        }
        match runs.last_mut() {
            Some(run) if c[run[run.len() - 1].1..start].iter().all(|x| separator(*x)) => run.push((start, i)),
            _ => runs.push(vec![(start, i)]),
        }
    }
    let mut hidden: Vec<Group> = Vec::new();
    for run in runs {
        // Dates and year ranges inside a run are kept; what lies between them is counted on its own.
        let mut pieces: Vec<Vec<Group>> = vec![Vec::new()];
        let mut k = 0;
        while k < run.len() {
            let year = |g: Group| g.1 - g.0 == 4 && (c[g.0] == '2' && c[g.0 + 1] == '0' || c[g.0] == '1' && c[g.0 + 1] == '9');
            let kept = if k + 3 <= run.len() && date(&c, &run[k..k + 3]) {
                3
            } else if k + 2 <= run.len() && year(run[k]) && year(run[k + 1]) {
                2
            } else {
                0
            };
            if kept > 0 {
                pieces.push(Vec::new());
                k += kept;
            } else {
                pieces.last_mut().unwrap().push(run[k]);
                k += 1;
            }
        }
        for p in pieces {
            if p.iter().map(|g| g.1 - g.0).sum::<usize>() >= 6 && !amount(&c, &p) {
                hidden.push((p[0].0, p[p.len() - 1].1));
            }
        }
    }
    let (mut out, mut copied) = (String::new(), 0);
    for (a, b) in hidden {
        out.extend(&c[copied..a]);
        out.push_str(MASK);
        copied = b;
    }
    out.extend(&c[copied..]);
    out
}

/// The decoded query values (three characters or more) of an address, its route's included.
fn query_values(url: &str) -> Vec<String> {
    url.split('?')
        .skip(1)
        .flat_map(|q| q.split('#').next().unwrap_or("").split('&'))
        .filter_map(|p| p.split_once('=').map(|(_, v)| percent_decode(&v.replace('+', " "))))
        .filter(|v| v.trim().chars().count() >= 3)
        .collect()
}

/// Replaces every occurrence, whatever the case.
fn hide(text: &str, value: &str) -> String {
    let lower = |c: char| c.to_lowercase().next().unwrap_or(c);
    let (t, v): (Vec<char>, Vec<char>) = (text.chars().collect(), value.trim().chars().map(lower).collect());
    let (mut out, mut i) = (String::new(), 0);
    while i < t.len() {
        if t.len() - i >= v.len() && t[i..i + v.len()].iter().map(|c| lower(*c)).eq(v.iter().copied()) {
            out.push_str(MASK);
            i += v.len();
        } else {
            out.push(t[i]);
            i += 1;
        }
    }
    out
}

/// A label or heading: masked before it is cut, so a cut cannot leave half an address standing.
fn label(v: &Value) -> Option<Value> {
    text(&Value::String(mask(v.as_str()?)), 60)
}

/// An element print. `href` and `frame` come raw and are cleaned here.
fn print(v: &Value, salt: &str) -> Option<Value> {
    v.as_object()?;
    let mut o = Map::new();
    let address = |v: &Value| v.as_str().map(|s| Value::String(if s.is_empty() { String::new() } else { url(s, salt) }));
    take(v, &mut o, "key", |v| text(v, 64));
    take(v, &mut o, "tag", |v| text(v, 40));
    take(v, &mut o, "role", |v| text(v, 40));
    take(v, &mut o, "name", label);
    take(v, &mut o, "ctx", label);
    take(v, &mut o, "id", |v| text(v, 80));
    take(v, &mut o, "href", address);
    take(v, &mut o, "path", |v| match v {
        Value::Array(a) => Some(Value::Array(a.iter().take(64).filter_map(|x| text(x, 40)).collect())),
        _ => text(v, 400),
    });
    take(v, &mut o, "frame", address);
    Some(Value::Object(o))
}

/// A page's title, unless it is only the address again (Chrome shows the address for a page with no title). What
/// the current or previous address asked for is taken out, then anything that names a person.
fn title(t: &str, raw_url: &str, previous: &str) -> String {
    let looks_like_address = t.contains("://") || (t.contains(['/', '?']) && (raw_url.contains(t) || percent_decode(raw_url).contains(t)));
    if looks_like_address {
        return String::new();
    }
    let mut values = [query_values(raw_url), query_values(previous)].concat();
    values.sort_by_key(|v| std::cmp::Reverse(v.len()));
    let t = values.iter().fold(t.to_string(), |t, v| hide(&t, v));
    mask(&t).chars().filter(|c| !c.is_control()).take(200).collect()
}

/// The event as it may be sent, or nothing when it is not one the contract knows.
pub fn event(e: &Value, salt: &str) -> Option<Value> {
    const VIA: &[&str] = &["open", "link", "back", "forward", "reload", "route", "typed", "new_tab"];
    const HOW: &[&str] = &["link", "back", "forward", "reload", "route", "typed", "closed_tab", "closed_browser", "crashed", "ended"];
    let kind = e.get("kind")?.as_str()?;
    let mut o = Map::new();
    o.insert("t".into(), Value::from(e.get("t")?.as_u64()?));
    take(e, &mut o, "visit", word);
    take(e, &mut o, "tab", word);
    o.insert("kind".into(), Value::from(kind));
    let address = |v: &Value| v.as_str().map(|s| Value::String(url(s, salt)));
    let print = |v: &Value| print(v, salt);
    let int = |v: &Value| v.as_u64().map(Value::from);
    match kind {
        "visit.start" => {
            take(e, &mut o, "url", address);
            let raw = e.get("url").and_then(Value::as_str).unwrap_or("");
            // `_previous` is read here and, like anything unnamed, never sent.
            let previous = e.get("_previous").and_then(Value::as_str).unwrap_or("");
            take(e, &mut o, "title", |v| v.as_str().map(|t| Value::String(title(t, raw, previous))));
            take(e, &mut o, "via", |v| one_of(v, VIA));
            take(e, &mut o, "from", word);
            take(e, &mut o, "page", numbers(2));
        }
        "visit.end" => {
            take(e, &mut o, "how", |v| one_of(v, HOW));
            take(e, &mut o, "to", address);
        }
        "view" => {
            take(e, &mut o, "rect", numbers(4));
            take(e, &mut o, "page", numbers(2));
            take(e, &mut o, "screen", numbers(4));
            take(e, &mut o, "on", flag);
            take(e, &mut o, "box", print);
        }
        "layout" => {
            take(e, &mut o, "els", |v| {
                let els = v.as_array()?.iter().take(MAX_LAYOUT).filter_map(|x| {
                    let mut one = Map::new();
                    take(x, &mut one, "el", print);
                    take(x, &mut one, "rect", numbers(4));
                    take(x, &mut one, "fixed", flag);
                    take(x, &mut one, "scroll", flag);
                    (one.contains_key("el") && one.contains_key("rect")).then_some(Value::Object(one))
                });
                Some(Value::Array(els.collect()))
            });
        }
        "click" => {
            take(e, &mut o, "el", print);
            take(e, &mut o, "at", numbers(2));
            take(e, &mut o, "xy", numbers(2));
            take(e, &mut o, "button", |v| number(v).or_else(|| one_of(v, &["left", "middle", "right", "key"])));
            take(e, &mut o, "n", int);
            take(e, &mut o, "active", flag);
            take(e, &mut o, "rect", numbers(4));
        }
        "answer" => {
            take(e, &mut o, "of", int);
            take(e, &mut o, "what", |v| one_of(v, &["navigated", "changed", "focused", "nothing"]));
            take(e, &mut o, "ms", number);
        }
        "hover" => {
            take(e, &mut o, "el", print);
            take(e, &mut o, "ms", number);
        }
        "field" => {
            take(e, &mut o, "el", print);
            take(e, &mut o, "what", |v| one_of(v, &["enter", "leave"]));
            take(e, &mut o, "ms", number);
            take(e, &mut o, "edits", number);
            take(e, &mut o, "erased", |v| number(v).or_else(|| flag(v)));
            take(e, &mut o, "filled", flag);
        }
        "health" => {
            take(e, &mut o, "what", |v| one_of(v, &["load", "request", "script", "slow"]));
            match o.get("what").and_then(Value::as_str)? {
                "load" => {
                    take(e, &mut o, "ms", number);
                    take(e, &mut o, "status", int);
                }
                "request" => {
                    take(e, &mut o, "status", int);
                    take(e, &mut o, "error", word);
                    take(e, &mut o, "host", |v| v.as_str().map(|s| Value::String(host(&format!("x://{s}")))));
                    take(e, &mut o, "res", word);
                }
                "script" => {
                    take(e, &mut o, "name", word);
                    take(e, &mut o, "host", |v| v.as_str().map(|s| Value::String(host(&format!("x://{s}")))));
                }
                _ => take(e, &mut o, "ms", number),
            }
        }
        _ => return None,
    }
    Some(Value::Object(o))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn user_info_query_values_tokens_and_plain_fragments_go() {
        let h = |v: &str| hash6("s", v);
        assert_eq!(url("https://ana:pw@Shop.Example.com:8443/a/b?q=red+shoes&page=2&flag&e=#top", "s"), format!("https://shop.example.com:8443/a/b?q={}&page={}&flag&e=", h("red+shoes"), h("2")));
        assert_eq!(url("https://x.test/#/cart/9f8e7d6c5b4a3f2e1d?sort=up", "s"), format!("https://x.test/#/cart/{}?sort={}", h("9f8e7d6c5b4a3f2e1d"), h("up")));
        assert_eq!(url("https://x.test/#access_token=abc", "s"), "https://x.test/");
        assert_eq!(url("/u/ana%40example.com/o;jsessionid=AB12", "s"), format!("/u/{}/o;jsessionid={}", h("ana%40example.com"), h("AB12")));
        assert_eq!(url("//cdn.test/x?k=1", "s"), format!("//cdn.test/x?k={}", h("1")));
        assert_eq!(url("#section", "s"), "");
        assert_eq!(url("data:text/html,secret", "s"), "data:");
        assert_eq!(url("mailto:ana@example.com", "s"), "mailto:");
        assert_eq!(url("javascript:pay('4111')", "s"), "javascript:");
        assert_eq!(url("chrome://settings/passwords?search=x", "s"), "chrome://settings/passwords");
        assert_eq!(url("about:blank", "s"), "about:blank");
        assert_ne!(url("https://x.test/?a=1", "s"), url("https://x.test/?a=1", "other"), "the salt is in the hash");
    }

    #[test]
    fn words_stay_and_identifiers_are_hashed() {
        for word in ["products", "how-to-reset-your-password-2024", "iphone15promax", "v2", "2024", "checkout_step_3", "index.html", "mp4", "Electronics", "en-US", "sha256", "ISO8601"] {
            assert!(!token_like(word), "{word}");
        }
        for token in ["9f8e7d6c5b4a", "550e8400-e29b-41d4-a716-446655440000", "1234567", "+91-98765-43210", "ana@example.com", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2ln", "x7Gh92kdLmQ0paZt", "k3j9x2m8q1w7", "session-AbC123dEf456GhI7", "qwertyuiopasdfghjklzxcvbnmqwertyu"] {
            assert!(token_like(token), "{token}");
        }
    }

    #[test]
    fn only_the_contracts_fields_get_through() {
        let e = json!({"t": 5, "visit": "v1", "tab": "t1", "kind": "click", "value": "hunter2", "at": [0.5, 0.5], "xy": [1, 2], "n": 1, "active": true, "button": "left",
            "el": {"key": "k", "tag": "A", "name": "Pay", "value": "4111", "href": "/p?card=4111", "path": ["BODY1", "A1"], "text": "x"}});
        let c = event(&e, "s").unwrap();
        assert_eq!(c, json!({"t": 5, "visit": "v1", "tab": "t1", "kind": "click", "at": [0.5, 0.5], "xy": [1, 2], "n": 1, "active": true, "button": "left",
            "el": {"key": "k", "tag": "A", "name": "Pay", "href": format!("/p?card={}", hash6("s", "4111")), "path": ["BODY1", "A1"]}}));
        assert!(event(&json!({"t": 1, "kind": "typed_text", "text": "x"}), "s").is_none());
        assert!(event(&json!({"kind": "click"}), "s").is_none(), "no time, no event");
        let health = event(&json!({"t": 1, "kind": "health", "what": "script", "name": "TypeError", "message": "secret", "host": "a@b.test"}), "s").unwrap();
        assert_eq!(health, json!({"t": 1, "kind": "health", "what": "script", "name": "TypeError", "host": "b.test"}));
    }

    #[test]
    fn a_scrolling_box_and_a_keyboard_click_keep_their_marks() {
        let layout = event(&json!({"t": 1, "kind": "layout", "els": [{"el": {"key": "k"}, "rect": [0, 0, 1, 1], "fixed": false, "scroll": true, "top": 9}]}), "s").unwrap();
        assert_eq!(layout["els"][0], json!({"el": {"key": "k"}, "rect": [0, 0, 1, 1], "fixed": false, "scroll": true}));
        let click = |b: &str| event(&json!({"t": 1, "kind": "click", "button": b}), "s").unwrap()["button"].clone();
        assert_eq!(click("key"), "key");
        assert!(click("Enter").is_null(), "which key was pressed stays out");
    }

    #[test]
    fn people_are_masked_and_prices_dates_and_counts_stay() {
        for (from, to) in [
            ("Signed in as ana.b+x@example.co.in.", "Signed in as …."),
            ("ana@exampl", "…"),
            ("Call +91 98765 43210 now", "Call +… now"),
            ("Card 4111-1111-1111-1111", "Card …"),
            ("Account 123456", "Account …"),
            ("(555) 123.4567", "(555) …"),
            ("28-12-2026 98765 43210", "28-12-2026 …"),
        ] {
            assert_eq!(mask(from), to);
        }
        for kept in ["Rs 1,24,999.00", "₹124999", "124999.00", "28 December 2026", "28-12-2026 12:30", "2026-12-28", "28.12.2026", "2024 - 2026", "12:30", "3 of 5", "Order 12345", "3 @ Rs 5", "@greenroom", "v1.2.3"] {
            assert_eq!(mask(kept), kept);
        }
    }

    #[test]
    fn element_words_are_masked_before_they_are_cut_and_titles_lose_what_was_asked_for() {
        let name = format!("{} ana@example.com", "x".repeat(50));
        let e = event(&json!({"t": 1, "kind": "hover", "el": {"name": name, "ctx": "Ticket 9876543"}}), "s").unwrap();
        assert_eq!(e["el"], json!({"name": format!("{} …", "x".repeat(50)), "ctx": "Ticket …"}));
        let start = json!({"t": 1, "kind": "visit.start", "url": "http://x.test/s?q=Red+Shoes&p=2", "_previous": "http://x.test/#/s?q=blue%20hat",
            "title": "red shoes, Blue Hat, page 2"});
        let c = event(&start, "s").unwrap();
        assert_eq!(c["title"], "…, …, page 2");
        assert!(c.get("_previous").is_none());
    }

    #[test]
    fn a_title_that_is_the_address_again_is_left_out() {
        let e = |t: &str| event(&json!({"t": 1, "kind": "visit.start", "url": "http://x.test:81/p?q=secret%20word", "title": t}), "s").unwrap()["title"].clone();
        assert_eq!(e("x.test:81/p?q=secret%20word"), "");
        assert_eq!(e("x.test:81/p?q=secret word"), "");
        assert_eq!(e("http://other/"), "");
        assert_eq!(e("Terms / Privacy"), "Terms / Privacy");
    }
}
