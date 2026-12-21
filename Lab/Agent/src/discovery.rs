//! Bonjour: advertise `_greenroomlab._tcp` on the wired interface only. The TXT record holds an
//! opaque device id and a display name, nothing else (no OS, no user, no addresses beyond the
//! A record the protocol needs). The host name is derived from the id, never from the machine's name.

use anyhow::Result;
use mdns_sd::{IfKind, ServiceDaemon, ServiceInfo};

use crate::config::SERVICE_TYPE;
use crate::protocol::PROTOCOL_VERSION;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Advert {
    pub device_id: String,
    pub name: String,
    pub port: u16,
}

impl Advert {
    /// The service instance name: opaque.
    pub fn instance(&self) -> String {
        format!("labagent-{}", &self.device_id[..self.device_id.len().min(8)])
    }

    /// `labagent-1a2b3c4d.local.`
    pub fn host_name(&self) -> String {
        format!("{}.local.", self.instance())
    }

    /// TXT record: exactly `id`, `name` and `v`.
    pub fn txt(&self) -> Vec<(String, String)> {
        vec![
            ("id".into(), self.device_id.clone()),
            ("name".into(), self.name.chars().take(60).collect()),
            ("v".into(), PROTOCOL_VERSION.to_string()),
        ]
    }
}

/// Keeps the advertisement alive; dropping it withdraws it.
pub struct Advertisement {
    daemon: ServiceDaemon,
    fullname: String,
}

impl Drop for Advertisement {
    fn drop(&mut self) {
        let _ = self.daemon.unregister(&self.fullname);
        let _ = self.daemon.shutdown();
    }
}

/// Starts advertising. `interface` is the wired interface name and `ip` its address; mDNS is
/// switched off on every other interface so the advert never leaves the lab network.
pub fn advertise(advert: &Advert, interface: &str, ip: std::net::Ipv4Addr) -> Result<Advertisement> {
    let daemon = ServiceDaemon::new()?;
    daemon.disable_interface(IfKind::All)?;
    daemon.enable_interface(IfKind::Name(interface.to_string()))?;
    let txt = advert.txt();
    let props: Vec<(&str, &str)> = txt.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
    let info = ServiceInfo::new(SERVICE_TYPE, &advert.instance(), &advert.host_name(), std::net::IpAddr::V4(ip), advert.port, &props[..])?;
    let fullname = info.get_fullname().to_string();
    daemon.register(info)?;
    Ok(Advertisement { daemon, fullname })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn advert() -> Advert {
        Advert { device_id: "0123456789abcdef".into(), name: "Lab Mac 1".into(), port: 8770 }
    }

    #[test]
    fn txt_has_only_id_name_and_version() {
        let keys: Vec<String> = advert().txt().into_iter().map(|(k, _)| k).collect();
        assert_eq!(keys, ["id", "name", "v"]);
    }

    #[test]
    fn names_are_derived_from_the_opaque_id_not_the_machine() {
        let a = advert();
        assert_eq!(a.instance(), "labagent-01234567");
        assert_eq!(a.host_name(), "labagent-01234567.local.");
        assert_eq!(crate::config::SERVICE_TYPE, "_greenroomlab._tcp.local.");
    }

    #[test]
    fn long_names_are_cut() {
        let mut a = advert();
        a.name = "x".repeat(200);
        assert_eq!(a.txt()[1].1.len(), 60);
    }
}
