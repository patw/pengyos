//! `pengyos-sync` — first-class OS syncing over Syncthing for PengyOS.

pub mod api;
#[cfg(feature = "cosmic")]
pub mod app;
pub mod profiles;

pub const APP_ID: &str = "io.catbee.pengyos.Sync";

#[cfg(test)]
mod tests {
    use super::api::*;
    use super::profiles::*;
    use std::cell::RefCell;

    struct FakeTransport {
        calls: RefCell<Vec<(String, String, Option<String>)>>,
    }

    impl FakeTransport {
        fn new() -> Self {
            Self {
                calls: RefCell::new(Vec::new()),
            }
        }
    }

    impl Transport for FakeTransport {
        fn request(&self, method: &str, path: &str, body: Option<&str>) -> Result<String, String> {
            self.calls.borrow_mut().push((
                method.to_string(),
                path.to_string(),
                body.map(String::from),
            ));
            match (method, path) {
                ("GET", "/rest/system/status") => Ok(r#"{"myID":"MY-DEVICE-ID"}"#.into()),
                ("GET", "/rest/system/version") => Ok(r#"{"version":"v2.2.0"}"#.into()),
                ("GET", "/rest/system/connections") => {
                    Ok(r#"{"connections":{"PEER-1":{"connected":true,"address":"10.0.0.5:22000"}}}"#.into())
                }
                ("GET", "/rest/config/devices") => Ok(
                    r#"[{"deviceID":"MY-DEVICE-ID","name":"self"},{"deviceID":"PEER-1","name":"behothinkpad","paused":false}]"#
                        .into(),
                ),
                ("GET", "/rest/config/folders") => Ok(
                    r#"[{"id":"pengyos-profile-waddle","label":"Waddle Browser","path":"/home/u/.config/Waddle","paused":false,"devices":[{"deviceID":"MY-DEVICE-ID"},{"deviceID":"PEER-1"}]}]"#
                        .into(),
                ),
                ("GET", p) if p.starts_with("/rest/db/status") => {
                    Ok(r#"{"state":"idle","needFiles":0,"globalFiles":3}"#.into())
                }
                ("GET", "/rest/cluster/pending/devices") => {
                    Ok(r#"{"PEER-2":{"name":"behopc","address":"10.0.0.9:22000"}}"#.into())
                }
                ("GET", "/rest/cluster/pending/folders") => Ok(
                    r#"{"pengyos-share-personal":{"offeredBy":{"PEER-1":{"label":"Personal"}}}}"#
                        .into(),
                ),
                _ => Ok("{}".into()),
            }
        }
    }

    #[test]
    fn parses_syncthing_config_xml() {
        let xml = r#"
<configuration version="37">
  <gui enabled="true" tls="false">
    <address>127.0.0.1:8384</address>
    <apikey>secret-api-key-123</apikey>
  </gui>
</configuration>"#;
        let (key, url) = parse_config_xml(xml).unwrap();
        assert_eq!(key, "secret-api-key-123");
        assert_eq!(url, "http://127.0.0.1:8384");
    }

    #[test]
    fn snapshot_parses_devices_folders_and_pending() {
        let client = SyncClient::new(FakeTransport::new());
        let snap = client.snapshot().unwrap();
        assert_eq!(snap.my_id, "MY-DEVICE-ID");
        assert_eq!(snap.version, "v2.2.0");
        assert_eq!(snap.devices.len(), 1);
        assert_eq!(snap.devices[0].name, "behothinkpad");
        assert!(snap.devices[0].connected);
        assert_eq!(snap.folders.len(), 1);
        assert!(snap.folders[0].is_profile);
        assert_eq!(snap.pending_devices.len(), 1);
        assert_eq!(snap.pending_devices[0].name, "behopc");
        assert_eq!(snap.pending_folders.len(), 1);
        assert_eq!(snap.pending_folders[0].id, "pengyos-share-personal");
        assert_eq!(snap.pending_folders[0].label, "Personal");
    }

    #[test]
    fn pair_device_shares_active_profiles() {
        let client = SyncClient::new(FakeTransport::new());
        client.pair_device("PEER-2", Some("behopc")).unwrap();
        let calls = client.transport.calls.borrow();
        assert!(calls.iter().any(|(m, p, _)| m == "PUT" && p == "/rest/config/devices/PEER-2"));
        assert!(calls
            .iter()
            .any(|(m, p, b)| m == "PUT"
                && p == "/rest/config/folders/pengyos-profile-waddle"
                && b.as_deref().unwrap_or("").contains("PEER-2")));
    }

    #[test]
    fn profile_lookup_and_share_id() {
        assert_eq!(find_profile("browser").unwrap().folder_id, "pengyos-profile-waddle");
        assert_eq!(find_profile("pengyos-profile-themes").unwrap().id, "themes");
        assert_eq!(share_folder_id("Personal"), "pengyos-share-personal");
        assert_eq!(share_folder_id("My Cool Folder!"), "pengyos-share-my-cool-folder");
    }
}
