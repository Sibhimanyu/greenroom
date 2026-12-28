//! What can be decided without a PC about the test browser: where to look for it, what it is started with, how its
//! debugging port is read, and which profile folders are ours to delete.

// Only the tests use most of this off Windows.
#![cfg_attr(not(windows), allow(dead_code))]

use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

/// Chrome first, then Edge (also Chromium).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Kind {
    pub name: &'static str,
    pub exe: &'static str,
    /// Below a Program Files or LocalAppData folder.
    folder: &'static str,
}

pub const CHROME: Kind = Kind { name: "Chrome", exe: "chrome.exe", folder: r"Google\Chrome\Application" };
pub const EDGE: Kind = Kind { name: "Microsoft Edge", exe: "msedge.exe", folder: r"Microsoft\Edge\Application" };

const ROOTS: &[&str] = &["ProgramW6432", "ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"];

#[derive(Debug, Clone, PartialEq)]
pub struct Browser {
    pub kind: Kind,
    pub path: String,
}

/// A registry value is only taken as the browser when it is that program, by a full path on a drive.
fn program_path(value: &str, exe: &str) -> Option<String> {
    let path = value.trim().trim_matches('"');
    let b = path.as_bytes();
    let on_a_drive = b.len() > 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && b[2] == b'\\';
    let named = path.rsplit('\\').next().is_some_and(|f| f.eq_ignore_ascii_case(exe));
    (on_a_drive && named).then(|| path.to_string())
}

/// `app_paths(exe)`: the App Paths values from the registry, the person's before the PC's.
pub fn find(app_paths: impl Fn(&str) -> Vec<String>, env: impl Fn(&str) -> Option<String>, exists: impl Fn(&str) -> bool) -> Option<Browser> {
    [CHROME, EDGE].into_iter().find_map(|kind| {
        let registered = app_paths(kind.exe).into_iter().filter_map(|v| program_path(&v, kind.exe));
        let usual = ROOTS.iter().filter_map(|r| env(r)).map(|root| format!(r"{root}\{}\{}", kind.folder, kind.exe));
        registered.chain(usual).find(|p| exists(p)).map(|path| Browser { kind, path })
    })
}

/// A new profile, a debugging port of Chrome's choosing on 127.0.0.1, and none of the questions a new profile asks.
/// Nothing here weakens the browser: the sandbox and the same-origin rules stay as they are.
pub fn arguments(profile: &str) -> Vec<String> {
    let mut all = vec![format!("--user-data-dir={profile}")];
    all.extend(
        [
            "--remote-debugging-port=0",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-sync",
            // Edge would otherwise sign the new profile in with the Windows account.
            "--disable-features=msImplicitSignin",
            "--disable-search-engine-choice-screen",
            "--hide-crash-restore-bubble",
            // Closing the last window ends it (no tray icon keeps it alive).
            "--disable-background-mode",
            "about:blank",
        ]
        .map(String::from),
    );
    all
}

/// One argument as `CreateProcessW` wants it.
pub fn quote(argument: &str) -> String {
    if !argument.is_empty() && !argument.contains([' ', '\t', '"']) {
        return argument.to_string();
    }
    let mut out = String::from("\"");
    let mut slashes = 0;
    for c in argument.chars() {
        match c {
            '\\' => slashes += 1,
            '"' => {
                out.extend(std::iter::repeat_n('\\', slashes * 2 + 1));
                out.push('"');
                slashes = 0;
            }
            _ => {
                out.extend(std::iter::repeat_n('\\', slashes));
                out.push(c);
                slashes = 0;
            }
        }
    }
    out.extend(std::iter::repeat_n('\\', slashes * 2));
    out.push('"');
    out
}

pub fn command_line(program: &str, arguments: &[String]) -> String {
    std::iter::once(program).chain(arguments.iter().map(String::as_str)).map(quote).collect::<Vec<_>>().join(" ")
}

pub const PORT_FILE: &str = "DevToolsActivePort";

/// The port, once the whole file is there (port, then the browser's socket path).
pub fn port(text: &str) -> Option<u16> {
    let mut lines = text.lines();
    let port: u16 = lines.next()?.trim().parse().ok()?;
    let path = lines.next()?;
    (port != 0 && path.starts_with("/devtools/")).then_some(port)
}

// ---- profile folders ----

const PREFIX: &str = "profile-";
const MARKER_FILE: &str = "greenroom-lab-profile";
const MARKER: &str = "Greenroom Lab test profile. Deleted when the test ends.\n";

/// A new empty profile folder under `root`, marked as ours.
pub fn new_profile(root: &Path) -> io::Result<PathBuf> {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    std::fs::create_dir_all(root)?;
    let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
    let folder = root.join(format!("{PREFIX}{}-{nanos}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::SeqCst)));
    // `create_dir`, not `_all`: it must not already exist.
    std::fs::create_dir(&folder)?;
    std::fs::write(folder.join(MARKER_FILE), MARKER)?;
    Ok(folder)
}

/// Directly in our folder, a real directory (not a link or junction), with our name and our marker.
pub fn is_ours(root: &Path, folder: &Path) -> bool {
    folder.parent() == Some(root)
        && folder.file_name().is_some_and(|n| n.to_string_lossy().starts_with(PREFIX))
        && std::fs::symlink_metadata(folder).is_ok_and(|m| m.is_dir() && !m.file_type().is_symlink())
        && std::fs::read_to_string(folder.join(MARKER_FILE)).is_ok_and(|t| t == MARKER)
}

/// Deletes a profile of ours; `false` when it is not ours, is in use, or something in it would not go. The marker goes
/// last, so a half-deleted folder is still known as ours next time.
pub fn remove_profile(root: &Path, folder: &Path) -> bool {
    if !is_ours(root, folder) {
        return false;
    }
    // Chrome on Windows holds `lockfile` open while it runs: it cannot be removed, and then nothing else is touched.
    let lock = folder.join("lockfile");
    if lock.exists() && std::fs::remove_file(&lock).is_err() {
        return false;
    }
    let Ok(entries) = std::fs::read_dir(folder) else { return false };
    let mut all = true;
    for entry in entries.flatten() {
        if entry.file_name() == MARKER_FILE {
            continue;
        }
        let path = entry.path();
        // Links are removed, never followed.
        all &= match entry.file_type() {
            Ok(t) if t.is_dir() => std::fs::remove_dir_all(&path).is_ok(),
            _ => std::fs::remove_file(&path).or_else(|_| std::fs::remove_dir(&path)).is_ok(),
        };
    }
    all && std::fs::remove_file(folder.join(MARKER_FILE)).is_ok() && std::fs::remove_dir(folder).is_ok()
}

/// Left-overs of a helper that was killed or a PC that lost power.
pub fn sweep(root: &Path) -> usize {
    let Ok(entries) = std::fs::read_dir(root) else { return 0 };
    entries.flatten().filter(|e| remove_profile(root, &e.path())).count()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(name: &str) -> Option<String> {
        match name {
            "ProgramFiles" => Some(r"C:\Program Files".into()),
            "ProgramFiles(x86)" => Some(r"C:\Program Files (x86)".into()),
            "LOCALAPPDATA" => Some(r"C:\Users\t\AppData\Local".into()),
            _ => None,
        }
    }

    #[test]
    fn chrome_is_found_before_edge_registry_before_folders() {
        let registered = r"D:\Apps\chrome.exe";
        let found = find(|e| if e == "chrome.exe" { vec![format!("\"{registered}\"")] } else { vec![] }, env, |_| true).unwrap();
        assert_eq!((found.kind, found.path.as_str()), (CHROME, registered));
        let user = r"C:\Users\t\AppData\Local\Google\Chrome\Application\chrome.exe";
        assert_eq!(find(|_| vec![], env, |p| p == user).unwrap().path, user);
        let edge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe";
        assert_eq!(find(|_| vec![], env, |p| p == edge).unwrap().kind, EDGE);
        // A registry value that is stale, another program or not a local path is passed over.
        assert!(find(|_| vec![r"C:\evil.exe".into(), r"\\server\share\chrome.exe".into(), "chrome.exe".into()], |_| None, |_| true).is_none());
        assert!(find(|_| vec![r"C:\gone\chrome.exe".into()], |_| None, |_| false).is_none());
    }

    #[test]
    fn the_browser_is_not_weakened_and_starts_blank_with_its_own_profile() {
        let a = arguments(r"C:\p");
        assert_eq!(a.first().unwrap(), r"--user-data-dir=C:\p");
        assert_eq!(a.last().unwrap(), "about:blank");
        assert!(a.contains(&"--remote-debugging-port=0".to_string()));
        for bad in ["--no-sandbox", "--disable-web-security", "--ignore-certificate-errors", "--remote-allow-origins", "--headless"] {
            assert!(!a.iter().any(|x| x.starts_with(bad)), "{bad}");
        }
    }

    #[test]
    fn arguments_are_quoted_as_windows_reads_them() {
        assert_eq!(quote("--x"), "--x");
        assert_eq!(quote(r"--user-data-dir=C:\Users\A B\p"), r#""--user-data-dir=C:\Users\A B\p""#);
        assert_eq!(quote(r#"a"b"#), r#""a\"b""#);
        assert_eq!(quote("a b\\"), "\"a b\\\\\"");
        assert_eq!(command_line(r"C:\Program Files\x.exe", &["y".into()]), r#""C:\Program Files\x.exe" y"#);
    }

    #[test]
    fn the_port_is_read_only_from_a_whole_file() {
        assert_eq!(port("51234\n/devtools/browser/abc"), Some(51234));
        for partial in ["", "51234", "51234\n", "5123", "0\n/devtools/browser/a", "x\n/devtools/browser/a"] {
            assert_eq!(port(partial), None, "{partial:?}");
        }
    }

    #[test]
    fn only_profiles_of_ours_are_ever_deleted() {
        let base = std::env::temp_dir().join(format!("grlab-web-rules-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let root = base.join("web-profiles");
        let ours = new_profile(&root).unwrap();
        std::fs::create_dir(ours.join("Default")).unwrap();
        std::fs::write(ours.join("Default/Cookies"), "c").unwrap();
        std::fs::write(ours.join("lockfile"), "").unwrap();
        // No marker, the wrong name, and somewhere else.
        let unmarked = root.join("profile-someone");
        std::fs::create_dir(&unmarked).unwrap();
        let misnamed = root.join("Default");
        std::fs::create_dir(&misnamed).unwrap();
        std::fs::write(misnamed.join(MARKER_FILE), MARKER).unwrap();
        let outside = new_profile(&base.join("elsewhere")).unwrap();
        assert!(!remove_profile(&root, &outside));
        #[cfg(unix)]
        {
            // A link to a real profile elsewhere is left alone.
            let link = root.join("profile-link");
            std::os::unix::fs::symlink(&outside, &link).unwrap();
            assert!(!remove_profile(&root, &link));
            // A link inside ours goes; what it points at stays.
            std::os::unix::fs::symlink(&outside, ours.join("link")).unwrap();
        }
        assert_eq!(sweep(&root), 1);
        assert!(!ours.exists() && unmarked.exists() && misnamed.exists() && outside.join(MARKER_FILE).exists());
        std::fs::remove_dir_all(&base).unwrap();
    }
}
