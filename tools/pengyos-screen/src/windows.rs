//! `windows`: the open windows' titles and app ids, from the compositor's
//! ext-foreign-toplevel-list-v1. Wayland gives clients no window positions;
//! where a window is comes from the picture.

use std::collections::BTreeMap;

use anyhow::{anyhow, Result};
use wayland_client::protocol::wl_registry;
use wayland_client::{event_created_child, Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols::ext::foreign_toplevel_list::v1::client::{
    ext_foreign_toplevel_handle_v1::{self, ExtForeignToplevelHandleV1},
    ext_foreign_toplevel_list_v1::{self, ExtForeignToplevelListV1},
};

#[derive(Debug, Clone, Default, serde::Serialize)]
pub struct Window {
    pub title: String,
    pub app_id: String,
}

#[derive(Default)]
struct State {
    list: Option<ExtForeignToplevelListV1>,
    windows: BTreeMap<u32, Window>,
}

impl Dispatch<wl_registry::WlRegistry, ()> for State {
    fn event(state: &mut Self, registry: &wl_registry::WlRegistry, event: wl_registry::Event, _: &(), _: &Connection, qh: &QueueHandle<Self>) {
        if let wl_registry::Event::Global { name, interface, .. } = event {
            if interface == ExtForeignToplevelListV1::interface().name {
                state.list = Some(registry.bind::<ExtForeignToplevelListV1, _, _>(name, 1, qh, ()));
            }
        }
    }
}

impl Dispatch<ExtForeignToplevelListV1, ()> for State {
    fn event(state: &mut Self, _: &ExtForeignToplevelListV1, event: ext_foreign_toplevel_list_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let ext_foreign_toplevel_list_v1::Event::Toplevel { toplevel } = event {
            state.windows.insert(toplevel.id().protocol_id(), Window::default());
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
            ext_foreign_toplevel_handle_v1::Event::Title { title } => state.windows.entry(id).or_default().title = title,
            ext_foreign_toplevel_handle_v1::Event::AppId { app_id } => state.windows.entry(id).or_default().app_id = app_id,
            ext_foreign_toplevel_handle_v1::Event::Closed => {
                state.windows.remove(&id);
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
    // One roundtrip for the toplevels, one for their titles and app ids.
    queue.roundtrip(&mut state)?;
    queue.roundtrip(&mut state)?;
    Ok(state.windows.into_values().collect())
}
