//! Bonjour: advertise `_greenroomlab._tcp` on the normal network (every interface, with its addresses kept up to date). The TXT record holds an
//! opaque device id and a display name, nothing else (no OS, no user, no addresses beyond the
//! A record the protocol needs). The host name is derived from the id, never from the machine's name.

use anyhow::Result;
use mdns_sd::{ServiceDaemon, ServiceInfo};

use crate::config::SERVICE_TYPE;
use crate::protocol::PROTOCOL_VERSION;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Advert {
    pub device_id: String,
    pub name: String,
    pub port: u16,
    /// Required permissions are still missing: the control room says "Setting up permissions".
    pub setup: bool,
}

impl Advert {
    /// The service instance name: opaque.
    pub fn instance(&self) -> String {
        format!("grlab-{}", &self.device_id[..self.device_id.len().min(8)])
    }

    /// `grlab-1a2b3c4d.local.`
    pub fn host_name(&self) -> String {
        format!("{}.local.", self.instance())
    }

    /// TXT record: `id`, `name`, `v`, and `setup=1` only while the tester Mac still needs permissions.
    pub fn txt(&self) -> Vec<(String, String)> {
        let mut txt = vec![
            ("id".into(), self.device_id.clone()),
            ("name".into(), self.name.chars().take(60).collect()),
            ("v".into(), PROTOCOL_VERSION.to_string()),
        ];
        if self.setup {
            txt.push(("setup".into(), "1".into()));
        }
        txt
    }
}

/// Keeps the advertisement alive; dropping it withdraws it.
pub struct Advertisement {
    daemon: ServiceDaemon,
    fullname: String,
    info: ServiceInfo,
}

impl Advertisement {
    /// Says it again. Registering the same record once more announces it and sends no goodbye.
    pub fn announce(&self) -> Result<()> {
        Ok(self.daemon.register(self.info.clone())?)
    }
}

impl Drop for Advertisement {
    fn drop(&mut self) {
        let _ = self.daemon.unregister(&self.fullname);
        let _ = self.daemon.shutdown();
    }
}

/// Starts advertising on every interface; the A records follow the Mac's addresses (Wi-Fi roaming, a new network).
pub fn advertise(advert: &Advert) -> Result<Advertisement> {
    let daemon = ServiceDaemon::new()?;
    let txt = advert.txt();
    let props: Vec<(&str, &str)> = txt.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
    let info = ServiceInfo::new(SERVICE_TYPE, &advert.instance(), &advert.host_name(), "", advert.port, &props[..])?.enable_addr_auto();
    let fullname = info.get_fullname().to_string();
    daemon.register(info.clone())?;
    Ok(Advertisement { daemon, fullname, info })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn advert() -> Advert {
        Advert { device_id: "0123456789abcdef".into(), name: "Lab Mac 1".into(), port: 8770, setup: false }
    }

    #[test]
    fn txt_has_only_id_name_and_version() {
        let keys: Vec<String> = advert().txt().into_iter().map(|(k, _)| k).collect();
        assert_eq!(keys, ["id", "name", "v"]);
        let still = Advert { setup: true, ..advert() };
        assert_eq!(still.txt().last(), Some(&("setup".to_string(), "1".to_string())));
    }

    #[test]
    fn names_are_derived_from_the_opaque_id_not_the_machine() {
        let a = advert();
        assert_eq!(a.instance(), "grlab-01234567");
        assert_eq!(a.host_name(), "grlab-01234567.local.");
        assert_eq!(crate::config::SERVICE_TYPE, "_greenroomlab._tcp.local.");
    }

    /// On the loopback interface only, so nothing leaves this computer: a browser hears the repeat and no goodbye.
    #[test]
    fn announcing_again_never_takes_the_laptop_away() {
        use mdns_sd::{IfKind, ServiceEvent};
        let only_here = || {
            let d = ServiceDaemon::new().unwrap();
            d.disable_interface(IfKind::All).unwrap();
            d.enable_interface(IfKind::LoopbackV4).unwrap();
            d
        };
        const TYPE: &str = "_grlabtest._tcp.local.";
        let browser = only_here();
        let heard = browser.browse(TYPE).unwrap();
        let daemon = only_here();
        let info = ServiceInfo::new(TYPE, "grlab-test", "grlab-test.local.", "127.0.0.1", 1, &[("id", "x")][..]).unwrap();
        daemon.register(info.clone()).unwrap();
        let advert = Advertisement { daemon, fullname: info.get_fullname().to_string(), info };
        let next = |wait: u64| {
            let until = std::time::Instant::now() + std::time::Duration::from_millis(wait);
            let mut got = Vec::new();
            while let Ok(e) = heard.recv_deadline(until) {
                match e {
                    ServiceEvent::ServiceResolved(_) => got.push("resolved"),
                    ServiceEvent::ServiceRemoved(..) => got.push("removed"),
                    _ => {}
                }
            }
            got
        };
        assert!(next(3000).contains(&"resolved"), "found on loopback");
        let said = advert.daemon.monitor().unwrap();
        for _ in 0..3 {
            advert.announce().unwrap();
            assert!(!next(1500).contains(&"removed"));
        }
        assert!(said.try_iter().filter(|e| matches!(e, mdns_sd::DaemonEvent::Announce(..))).count() >= 3, "each one was sent");
    }

    #[test]
    fn long_names_are_cut() {
        let mut a = advert();
        a.name = "x".repeat(200);
        assert_eq!(a.txt()[1].1.len(), 60);
    }
}
