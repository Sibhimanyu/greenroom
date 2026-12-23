//! The adapter that carries the host's connection and its MAC address (Wake-on-LAN), as `control::interface_of`
//! does with `getifaddrs` on macOS.

use std::net::IpAddr;

use windows_sys::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, NO_ERROR};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    GetAdaptersAddresses, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER, GAA_FLAG_SKIP_MULTICAST, IP_ADAPTER_ADDRESSES_LH,
};
use windows_sys::Win32::Networking::WinSock::{AF_INET, AF_INET6, AF_UNSPEC, SOCKADDR_IN, SOCKADDR_IN6};

/// None on loopback and on adapters without a MAC.
pub fn interface_of(local: IpAddr) -> Option<(String, String)> {
    let local = local.to_canonical();
    if local.is_loopback() {
        return None;
    }
    let flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    let mut size = 16 * 1024u32;
    for _ in 0..3 {
        // u64s for alignment.
        let mut buf = vec![0u64; (size as usize).div_ceil(8)];
        let first = buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH;
        // SAFETY: the buffer holds `size` bytes.
        let rc = unsafe { GetAdaptersAddresses(AF_UNSPEC as u32, flags, std::ptr::null(), first, &mut size) };
        if rc == ERROR_BUFFER_OVERFLOW {
            continue;
        }
        if rc != NO_ERROR {
            return None;
        }
        let mut adapter = first as *const IP_ADAPTER_ADDRESSES_LH;
        while !adapter.is_null() {
            // SAFETY: a node of the list just filled in, which `buf` keeps alive.
            let a = unsafe { &*adapter };
            adapter = a.Next;
            let mut unicast = a.FirstUnicastAddress;
            while !unicast.is_null() {
                // SAFETY: a node of the adapter's address list.
                let u = unsafe { &*unicast };
                unicast = u.Next;
                let sa = u.Address.lpSockaddr;
                if sa.is_null() {
                    continue;
                }
                // SAFETY: read as the type its family says it is.
                let ip = unsafe {
                    match (*sa).sa_family {
                        AF_INET => IpAddr::from((*(sa as *const SOCKADDR_IN)).sin_addr.S_un.S_addr.to_ne_bytes()),
                        AF_INET6 => IpAddr::from((*(sa as *const SOCKADDR_IN6)).sin6_addr.u.Byte),
                        _ => continue,
                    }
                };
                if ip == local {
                    let len = (a.PhysicalAddressLength as usize).min(a.PhysicalAddress.len());
                    let mac = crate::control::format_mac(&a.PhysicalAddress[..len])?;
                    // SAFETY: the adapter's name, inside `buf`.
                    return Some((unsafe { super::from_wide(a.FriendlyName) }, mac));
                }
            }
        }
        return None;
    }
    None
}
