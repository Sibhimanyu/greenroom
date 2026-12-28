//! A program file's own version resource: its version number and what it calls itself. Static facts about the file,
//! never anything on screen.

use std::ffi::c_void;

use windows::core::HSTRING;
use windows::Win32::Storage::FileSystem::{GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW, VS_FIXEDFILEINFO};

fn resource(path: &str) -> Option<Vec<u8>> {
    let path = HSTRING::from(path);
    // SAFETY: the size asked for is the size of the buffer filled.
    unsafe {
        let size = GetFileVersionInfoSizeW(&path, None);
        if size == 0 {
            return None;
        }
        let mut data = vec![0u8; size as usize];
        GetFileVersionInfoW(&path, None, size, data.as_mut_ptr().cast()).ok()?;
        Some(data)
    }
}

/// A block inside the resource: its pointer and length.
fn value(data: &[u8], name: &str) -> Option<(*const c_void, u32)> {
    let mut pointer = std::ptr::null_mut();
    let mut length = 0;
    // SAFETY: `data` is a version resource; the pointer it gives lies inside it.
    let found = unsafe { VerQueryValueW(data.as_ptr().cast(), &HSTRING::from(name), &mut pointer, &mut length) };
    (found.as_bool() && !pointer.is_null() && length > 0).then_some((pointer as *const c_void, length))
}

pub fn version(path: &str) -> Option<String> {
    let data = resource(path)?;
    let (pointer, length) = value(&data, "\\")?;
    if (length as usize) < std::mem::size_of::<VS_FIXEDFILEINFO>() {
        return None;
    }
    // SAFETY: the root block is a VS_FIXEDFILEINFO of at least this size.
    let info = unsafe { std::ptr::read_unaligned(pointer as *const VS_FIXEDFILEINFO) };
    let (high, low) = (info.dwFileVersionMS, info.dwFileVersionLS);
    Some(format!("{}.{}.{}.{}", high >> 16, high & 0xFFFF, low >> 16, low & 0xFFFF))
}

/// `FileDescription`, the name Windows itself shows ("Google Chrome", "Notepad").
pub fn description(path: &str) -> Option<String> {
    let data = resource(path)?;
    let (pointer, length) = value(&data, "\\VarFileInfo\\Translation")?;
    if length < 4 {
        return None;
    }
    // SAFETY: the block holds at least one (language, code page) pair of u16.
    let pair = unsafe { std::slice::from_raw_parts(pointer as *const u16, 2) };
    let key = format!("\\StringFileInfo\\{:04x}{:04x}\\FileDescription", pair[0], pair[1]);
    let (pointer, length) = value(&data, &key)?;
    // SAFETY: a string value of `length` UTF-16 units.
    let units = unsafe { std::slice::from_raw_parts(pointer as *const u16, length as usize) };
    let end = units.iter().position(|&c| c == 0).unwrap_or(units.len());
    Some(String::from_utf16_lossy(&units[..end]).trim().to_string()).filter(|s| !s.is_empty())
}
