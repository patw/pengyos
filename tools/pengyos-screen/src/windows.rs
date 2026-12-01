//! `windows`: the open windows' titles and app ids, and (on COSMIC) which one has
//! the keyboard focus.
//!
//! Titles and app ids come from ext-foreign-toplevel-list-v1, which has no states
//! at all. COSMIC's own zcosmic_toplevel_info_v1 does have them, so `focused` is
//! filled in when the compositor offers it and is `null` when it does not.
//!
//! Measured on COSMIC 26.11.36 (2026-12-01, beholaptop) while writing this: the
//! v2+ path (`get_cosmic_toplevel`, which is also the only path that would carry a
//! window's rectangle) is answered with nothing — the request goes out, the handle
//! is created, and no state or geometry event ever arrives, with or without
//! wl_compositor bound (cosmic-comp filters this protocol through
//! `client_not_sandboxed`, and a plain binary has no security context to satisfy
//! it). The deprecated version-1 path does deliver: bind version 1 and the
//! compositor sends `toplevel` plus title, app id and state for each. So this
//! binds version 1 and takes the window list from there, which means **no
//! geometry**: where a window is still comes from `shot`, as spec.md says.
//!
//! If cosmic-comp ever answers the v2 request for unprivileged clients, this can
//! bind `version.min(3)` and add the geometry event back.

use std::collections::BTreeMap;

use anyhow::{anyhow, Result};
use wayland_client::protocol::wl_registry;
use wayland_client::{event_created_child, Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols::ext::foreign_toplevel_list::v1::client::{
    ext_foreign_toplevel_handle_v1::{self, ExtForeignToplevelHandleV1},
    ext_foreign_toplevel_list_v1::{self, ExtForeignToplevelListV1},
};

/// COSMIC's toplevel protocol, generated from the vendored XML (the panel's).
pub mod cosmic {
    #![allow(dead_code, non_camel_case_types, unused_unsafe, unused_variables)]
    #![allow(non_upper_case_globals, non_snake_case, unused_imports)]
    use wayland_client;
    use wayland_client::backend as wayland_backend;
    use wayland_client::protocol::*;
    use wayland_protocols::ext::foreign_toplevel_list::v1::client::*;
    use wayland_protocols::ext::workspace::v1::client::*;

    /// Workspace handles: unused here, but the toplevel protocol's (deprecated)
    /// workspace events name the type, so it has to exist and be generated.
    pub mod workspace {
        #![allow(dead_code, non_camel_case_types)]
        use wayland_client;
        use wayland_client::backend as wayland_backend;
        use wayland_client::protocol::*;

        pub mod __interfaces {
            use wayland_client::backend as wayland_backend;
            use wayland_client::protocol::__interfaces::*;
            wayland_scanner::generate_interfaces!("protocol/cosmic-workspace-unstable-v1.xml");
        }
        use self::__interfaces::*;

        wayland_scanner::generate_client_code!("protocol/cosmic-workspace-unstable-v1.xml");
    }

    pub mod toplevel_info {
        #![allow(dead_code, non_camel_case_types)]
        use wayland_client;
        use wayland_client::backend as wayland_backend;
        use wayland_client::protocol::*;
        use wayland_protocols::ext::foreign_toplevel_list::v1::client::*;
        use wayland_protocols::ext::workspace::v1::client::*;
        use super::workspace::*;

        pub mod __interfaces {
            use wayland_client::backend as wayland_backend;
            use wayland_client::protocol::__interfaces::*;
            use wayland_protocols::ext::foreign_toplevel_list::v1::client::__interfaces::*;
            use wayland_protocols::ext::workspace::v1::client::__interfaces::*;
            use super::super::workspace::__interfaces::*;
            wayland_scanner::generate_interfaces!("protocol/cosmic-toplevel-info-unstable-v1.xml");
        }
        use self::__interfaces::*;

        wayland_scanner::generate_client_code!("protocol/cosmic-toplevel-info-unstable-v1.xml");
    }
}

use cosmic::toplevel_info::zcosmic_toplevel_handle_v1::{self, ZcosmicToplevelHandleV1};
use cosmic::toplevel_info::zcosmic_toplevel_info_v1::{self, ZcosmicToplevelInfoV1};

#[derive(Debug, Clone, Default, serde::Serialize)]
pub struct Window {
    pub title: String,
    pub app_id: String,
    /// The window that has the keyboard focus: where `type` and `key` will land.
    /// `null` when the compositor does not offer COSMIC's toplevel protocol.
    pub focused: Option<bool>,
    pub minimized: Option<bool>,
}

#[derive(Default)]
struct State {
    list: Option<ExtForeignToplevelListV1>,
    info: Option<ZcosmicToplevelInfoV1>,
    /// From ext-foreign-toplevel-list: always available, titles and app ids only.
    plain: BTreeMap<u32, Window>,
    /// From COSMIC's extension: same windows plus focus and state.
    cosmic: BTreeMap<u32, Window>,
}

impl Dispatch<wl_registry::WlRegistry, ()> for State {
    fn event(state: &mut Self, registry: &wl_registry::WlRegistry, event: wl_registry::Event, _: &(), _: &Connection, qh: &QueueHandle<Self>) {
        if let wl_registry::Event::Global { name, interface, version } = event {
            if interface == ExtForeignToplevelListV1::interface().name {
                state.list = Some(registry.bind::<ExtForeignToplevelListV1, _, _>(name, 1, qh, ()));
            } else if interface == ZcosmicToplevelInfoV1::interface().name {
                // Version 1 on purpose: see the note at the top of this file.
                state.info = Some(registry.bind::<ZcosmicToplevelInfoV1, _, _>(name, version.min(1), qh, ()));
            }
        }
    }
}

impl Dispatch<ExtForeignToplevelListV1, ()> for State {
    fn event(state: &mut Self, _: &ExtForeignToplevelListV1, event: ext_foreign_toplevel_list_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let ext_foreign_toplevel_list_v1::Event::Toplevel { toplevel } = event {
            state.plain.insert(toplevel.id().protocol_id(), Window::default());
        }
    }

    event_created_child!(State, ExtForeignToplevelListV1, [
        ext_foreign_toplevel_list_v1::EVT_TOPLEVEL_OPCODE => (ExtForeignToplevelHandleV1, ()),
    ]);
}

impl Dispatch<ExtForeignToplevelHandleV1, ()> for State {
    fn event(state: &mut Self, handle: &ExtForeignToplevelHandleV1, event: ext_foreign_toplevel_handle_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        let id = handle.id().protocol_id();
        match event {
            ext_foreign_toplevel_handle_v1::Event::Title { title } => state.plain.entry(id).or_default().title = title,
            ext_foreign_toplevel_handle_v1::Event::AppId { app_id } => state.plain.entry(id).or_default().app_id = app_id,
            ext_foreign_toplevel_handle_v1::Event::Closed => {
                state.plain.remove(&id);
            }
            _ => {}
        }
    }
}

impl Dispatch<ZcosmicToplevelInfoV1, ()> for State {
    fn event(state: &mut Self, _: &ZcosmicToplevelInfoV1, event: zcosmic_toplevel_info_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let zcosmic_toplevel_info_v1::Event::Toplevel { toplevel } = event {
            state.cosmic.insert(toplevel.id().protocol_id(), Window::default());
        }
    }

    event_created_child!(State, ZcosmicToplevelInfoV1, [
        zcosmic_toplevel_info_v1::EVT_TOPLEVEL_OPCODE => (ZcosmicToplevelHandleV1, ()),
    ]);
}

impl Dispatch<ZcosmicToplevelHandleV1, ()> for State {
    fn event(state: &mut Self, handle: &ZcosmicToplevelHandleV1, event: zcosmic_toplevel_handle_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        let id = handle.id().protocol_id();
        match event {
            zcosmic_toplevel_handle_v1::Event::Title { title } => state.cosmic.entry(id).or_default().title = title,
            zcosmic_toplevel_handle_v1::Event::AppId { app_id } => state.cosmic.entry(id).or_default().app_id = app_id,
            zcosmic_toplevel_handle_v1::Event::State { state: raw } => {
                // An array of u32 state values: 1 minimized, 2 activated.
                let flags: Vec<u32> = raw.chunks_exact(4).map(|b| u32::from_ne_bytes(b[0..4].try_into().unwrap())).collect();
                let w = state.cosmic.entry(id).or_default();
                w.focused = Some(flags.contains(&(zcosmic_toplevel_handle_v1::State::Activated as u32)));
                w.minimized = Some(flags.contains(&(zcosmic_toplevel_handle_v1::State::Minimized as u32)));
            }
            zcosmic_toplevel_handle_v1::Event::Closed => {
                state.cosmic.remove(&id);
            }
            _ => {}
        }
    }
}

pub fn list() -> Result<Vec<Window>> {
    let conn = Connection::connect_to_env().map_err(|e| anyhow!("no Wayland display to ask ({e})"))?;
    let mut queue = conn.new_event_queue();
    let qh = queue.handle();
    conn.display().get_registry(&qh, ());
    let mut state = State::default();
    queue.roundtrip(&mut state)?;
    if state.list.is_none() {
        return Err(anyhow!("the compositor does not offer ext-foreign-toplevel-list-v1"));
    }
    // Roundtrips until it stops changing: the toplevels, then their titles, app
    // ids and (COSMIC's) states.
    let mut seen = (0usize, 0usize);
    for _ in 0..8 {
        queue.roundtrip(&mut state)?;
        let got = (state.plain.len(), state.cosmic.len());
        if got == seen {
            break;
        }
        seen = got;
    }
    // COSMIC's list is the same windows with focus on top of them, so prefer it;
    // fall back to the plain one if it came back empty (a compositor that offers
    // the protocol and then sends nothing).
    let mut out: Vec<Window> = if state.cosmic.is_empty() { state.plain.into_values().collect() } else { state.cosmic.into_values().collect() };
    // A window that was closed between the two roundtrips can have no title yet.
    out.retain(|w| !w.title.is_empty() || !w.app_id.is_empty());
    Ok(out)
}
