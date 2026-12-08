//! A small client for OpenRGB's SDK protocol, written from OpenRGB's own protocol document
//! (Documentation/OpenRGBSDK.md, release 1.1). Only what the daemon needs: the device list,
//! switching a device to its direct (software-driven) mode, and sending LED colours.
//!
//! Protocol version: we ask for 5, the last one with the index-based device ids. The 1.1
//! server speaks 6 and serves 5 to a client that asks for it; an older server gets what it has.

use anyhow::{Context, Result, anyhow, bail};
use serde::Serialize;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::sync::mpsc::{Receiver, RecvTimeoutError, channel};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::thread;
use std::time::Duration;

pub const CLIENT_PROTOCOL: u32 = 5;
const MAGIC: &[u8; 4] = b"ORGB";

const PKT_REQUEST_CONTROLLER_COUNT: u32 = 0;
const PKT_REQUEST_CONTROLLER_DATA: u32 = 1;
const PKT_REQUEST_PROTOCOL_VERSION: u32 = 40;
const PKT_SET_CLIENT_NAME: u32 = 50;
const PKT_DEVICE_LIST_UPDATED: u32 = 100;
const PKT_RESIZEZONE: u32 = 1000;
const PKT_UPDATELEDS: u32 = 1050;
const PKT_UPDATEMODE: u32 = 1101;

pub const COLOR_MODE_PER_LED: u32 = 1;
pub const COLOR_MODE_MODE_SPECIFIC: u32 = 2;
pub const MODE_FLAG_HAS_PER_LED_COLOR: u32 = 1 << 5;
pub const MODE_FLAG_HAS_MODE_SPECIFIC_COLOR: u32 = 1 << 6;

/// OpenRGB's device types, in its enum order (RGBControllerInterface.h).
pub const DEVICE_TYPES: &[&str] = &[
    "motherboard",
    "ram",
    "gpu",
    "cooler",
    "ledstrip",
    "keyboard",
    "mouse",
    "mousemat",
    "headset",
    "headset-stand",
    "gamepad",
    "light",
    "speaker",
    "virtual",
    "storage",
    "case",
    "microphone",
    "accessory",
    "keypad",
    "laptop",
    "monitor",
];

pub fn device_type_name(t: i32) -> &'static str {
    usize::try_from(t)
        .ok()
        .and_then(|i| DEVICE_TYPES.get(i))
        .copied()
        .unwrap_or("unknown")
}

#[derive(Clone, Debug, Serialize)]
pub struct Mode {
    pub name: String,
    #[serde(skip)]
    pub value: i32,
    #[serde(skip)]
    pub flags: u32,
    #[serde(skip)]
    pub speed_min: u32,
    #[serde(skip)]
    pub speed_max: u32,
    #[serde(skip)]
    pub brightness_min: u32,
    #[serde(skip)]
    pub brightness_max: u32,
    #[serde(skip)]
    pub colors_min: u32,
    #[serde(skip)]
    pub colors_max: u32,
    #[serde(skip)]
    pub speed: u32,
    #[serde(skip)]
    pub brightness: u32,
    #[serde(skip)]
    pub direction: u32,
    #[serde(skip)]
    pub color_mode: u32,
    #[serde(skip)]
    pub colors: Vec<u32>,
}

#[derive(Clone, Debug, Serialize)]
pub struct Matrix {
    pub height: u32,
    pub width: u32,
    /// Row-major; each cell is an LED index within the zone, or u32::MAX for no LED.
    #[serde(skip)]
    pub cells: Vec<u32>,
}

#[derive(Clone, Debug, Serialize)]
pub struct Zone {
    pub name: String,
    pub leds: u32,
    /// The LED count can be set (an addressable header: OpenRGB cannot see what is
    /// plugged in, so it starts at 0 until someone says how many LEDs there are).
    pub resizable: bool,
    pub leds_max: u32,
    pub matrix: Option<Matrix>,
}

#[derive(Clone, Debug, Serialize)]
pub struct Device {
    pub index: u32,
    #[serde(rename = "type")]
    pub kind: &'static str,
    pub name: String,
    pub vendor: String,
    pub description: String,
    pub location: String,
    #[serde(skip)]
    pub serial: String,
    pub modes: Vec<Mode>,
    pub active_mode: i32,
    pub zones: Vec<Zone>,
    pub leds: usize,
}

impl Device {
    pub fn find_mode(&self, name: &str) -> Option<usize> {
        self.modes
            .iter()
            .position(|m| m.name.eq_ignore_ascii_case(name))
    }

    /// Talks over I2C/SMBus (GPUs, RAM, many motherboards): slow buses, so fewer frames.
    pub fn is_slow_bus(&self) -> bool {
        let l = self.location.to_ascii_lowercase();
        l.starts_with("i2c") || l.contains("smbus")
    }
}

/// RGBColor on the wire: 0x00BBGGRR, little-endian.
pub fn pack(c: [u8; 3]) -> u32 {
    c[0] as u32 | (c[1] as u32) << 8 | (c[2] as u32) << 16
}

#[cfg(test)]
pub fn unpack(v: u32) -> [u8; 3] {
    [v as u8, (v >> 8) as u8, (v >> 16) as u8]
}

// ---------------------------------------------------------------------------------------
// Wire encoding

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Reader { buf, pos: 0 }
    }
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        if self.pos + n > self.buf.len() {
            bail!(
                "controller data ends early (wanted {n} bytes at {} of {})",
                self.pos,
                self.buf.len()
            );
        }
        let s = &self.buf[self.pos..self.pos + n];
        self.pos += n;
        Ok(s)
    }
    fn u16(&mut self) -> Result<u16> {
        Ok(u16::from_le_bytes(self.take(2)?.try_into()?))
    }
    fn u32(&mut self) -> Result<u32> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into()?))
    }
    fn i32(&mut self) -> Result<i32> {
        Ok(i32::from_le_bytes(self.take(4)?.try_into()?))
    }
    /// A u16 length (counting the NUL) then the bytes.
    fn string(&mut self) -> Result<String> {
        let n = self.u16()? as usize;
        let b = self.take(n)?;
        let b = b.strip_suffix(&[0]).unwrap_or(b);
        Ok(String::from_utf8_lossy(b).into_owned())
    }
}

fn put_string(out: &mut Vec<u8>, s: &str) {
    out.extend_from_slice(&((s.len() + 1) as u16).to_le_bytes());
    out.extend_from_slice(s.as_bytes());
    out.push(0);
}

fn parse_mode(r: &mut Reader, proto: u32) -> Result<Mode> {
    let name = r.string()?;
    let value = if proto < 6 { r.i32()? } else { 0 };
    let flags = r.u32()?;
    let speed_min = r.u32()?;
    let speed_max = r.u32()?;
    let (brightness_min, brightness_max) = if proto >= 3 {
        (r.u32()?, r.u32()?)
    } else {
        (0, 0)
    };
    let colors_min = r.u32()?;
    let colors_max = r.u32()?;
    let speed = r.u32()?;
    let brightness = if proto >= 3 { r.u32()? } else { 0 };
    let direction = r.u32()?;
    let color_mode = r.u32()?;
    let n = r.u16()? as usize;
    let mut colors = Vec::with_capacity(n);
    for _ in 0..n {
        colors.push(r.u32()?);
    }
    Ok(Mode {
        name,
        value,
        flags,
        speed_min,
        speed_max,
        brightness_min,
        brightness_max,
        colors_min,
        colors_max,
        speed,
        brightness,
        direction,
        color_mode,
        colors,
    })
}

pub fn encode_mode(m: &Mode, proto: u32) -> Vec<u8> {
    let mut o = Vec::new();
    put_string(&mut o, &m.name);
    if proto < 6 {
        o.extend_from_slice(&m.value.to_le_bytes());
    }
    o.extend_from_slice(&m.flags.to_le_bytes());
    o.extend_from_slice(&m.speed_min.to_le_bytes());
    o.extend_from_slice(&m.speed_max.to_le_bytes());
    if proto >= 3 {
        o.extend_from_slice(&m.brightness_min.to_le_bytes());
        o.extend_from_slice(&m.brightness_max.to_le_bytes());
    }
    o.extend_from_slice(&m.colors_min.to_le_bytes());
    o.extend_from_slice(&m.colors_max.to_le_bytes());
    o.extend_from_slice(&m.speed.to_le_bytes());
    if proto >= 3 {
        o.extend_from_slice(&m.brightness.to_le_bytes());
    }
    o.extend_from_slice(&m.direction.to_le_bytes());
    o.extend_from_slice(&m.color_mode.to_le_bytes());
    o.extend_from_slice(&(m.colors.len() as u16).to_le_bytes());
    for c in &m.colors {
        o.extend_from_slice(&c.to_le_bytes());
    }
    o
}

fn parse_matrix(r: &mut Reader) -> Result<Option<Matrix>> {
    let len = r.u16()? as usize;
    if len == 0 {
        return Ok(None);
    }
    let height = r.u32()?;
    let width = r.u32()?;
    let cells_n = (len.saturating_sub(8)) / 4;
    if cells_n != (height as usize) * (width as usize) {
        bail!("matrix map {height}x{width} does not match its length {len}");
    }
    let mut cells = Vec::with_capacity(cells_n);
    for _ in 0..cells_n {
        cells.push(r.u32()?);
    }
    Ok(Some(Matrix {
        height,
        width,
        cells,
    }))
}

fn parse_zone(r: &mut Reader, proto: u32) -> Result<Zone> {
    let name = r.string()?;
    let _zone_type = r.i32()?;
    let leds_min = r.u32()?;
    let leds_max = r.u32()?;
    let leds = r.u32()?;
    let matrix = parse_matrix(r)?;
    if proto >= 4 {
        let n = r.u16()?;
        for _ in 0..n {
            let _name = r.string()?;
            let _type = r.i32()?;
            let _start = r.u32()?;
            let _count = r.u32()?;
            if proto >= 6 {
                let _ = parse_matrix(r)?;
                let _flags = r.u32()?;
            }
        }
    }
    if proto >= 5 {
        let _flags = r.u32()?;
    }
    Ok(Zone {
        name,
        leds,
        resizable: leds_min != leds_max,
        leds_max,
        matrix,
    })
}

/// Parses a NET_PACKET_ID_REQUEST_CONTROLLER_DATA response (data_size included).
pub fn parse_device(index: u32, data: &[u8], proto: u32) -> Result<Device> {
    let mut r = Reader::new(data);
    let _size = r.u32()?;
    let kind = device_type_name(r.i32()?);
    let name = r.string()?;
    let vendor = if proto >= 1 {
        r.string()?
    } else {
        String::new()
    };
    let description = r.string()?;
    let _version = r.string()?;
    let serial = r.string()?;
    let location = r.string()?;
    let n_modes = r.u16()? as usize;
    let active_mode = r.i32()?;
    let mut modes = Vec::with_capacity(n_modes);
    for _ in 0..n_modes {
        modes.push(parse_mode(&mut r, proto)?);
    }
    let n_zones = r.u16()? as usize;
    let mut zones = Vec::with_capacity(n_zones);
    for _ in 0..n_zones {
        zones.push(parse_zone(&mut r, proto)?);
    }
    let n_leds = r.u16()? as usize;
    for _ in 0..n_leds {
        let _name = r.string()?;
        if proto < 6 {
            let _value = r.u32()?;
        }
    }
    // colors, display names and flags follow; nothing we need.
    let total: u32 = zones.iter().map(|z| z.leds).sum();
    if total as usize != n_leds {
        bail!("{name}: zones hold {total} LEDs but the device lists {n_leds}");
    }
    Ok(Device {
        index,
        kind,
        name,
        vendor,
        description,
        location,
        serial,
        modes,
        active_mode,
        zones,
        leds: n_leds,
    })
}

pub fn packet(dev: u32, id: u32, data: &[u8]) -> Vec<u8> {
    let mut p = Vec::with_capacity(16 + data.len());
    p.extend_from_slice(MAGIC);
    p.extend_from_slice(&dev.to_le_bytes());
    p.extend_from_slice(&id.to_le_bytes());
    p.extend_from_slice(&(data.len() as u32).to_le_bytes());
    p.extend_from_slice(data);
    p
}

pub fn updateleds_data(colors: &[u32]) -> Vec<u8> {
    let size = 4 + 2 + 4 * colors.len();
    let mut d = Vec::with_capacity(size);
    d.extend_from_slice(&(size as u32).to_le_bytes());
    d.extend_from_slice(&(colors.len() as u16).to_le_bytes());
    for c in colors {
        d.extend_from_slice(&c.to_le_bytes());
    }
    d
}

pub fn updatemode_data(mode_idx: usize, m: &Mode, proto: u32) -> Vec<u8> {
    let body = encode_mode(m, proto);
    let size = 4 + 4 + body.len();
    let mut d = Vec::with_capacity(size);
    d.extend_from_slice(&(size as u32).to_le_bytes());
    d.extend_from_slice(&(mode_idx as i32).to_le_bytes());
    d.extend_from_slice(&body);
    d
}

// ---------------------------------------------------------------------------------------
// The connection

struct Packet {
    #[allow(dead_code)]
    dev: u32,
    id: u32,
    data: Vec<u8>,
}

pub struct Client {
    stream: TcpStream,
    rx: Receiver<Packet>,
    pub proto: u32,
    list_changed: Arc<AtomicBool>,
    closed: Arc<AtomicBool>,
}

fn read_packet(s: &mut TcpStream) -> Result<Packet> {
    let mut h = [0u8; 16];
    s.read_exact(&mut h)?;
    if &h[0..4] != MAGIC {
        bail!("not an OpenRGB SDK packet");
    }
    let dev = u32::from_le_bytes(h[4..8].try_into()?);
    let id = u32::from_le_bytes(h[8..12].try_into()?);
    let size = u32::from_le_bytes(h[12..16].try_into()?) as usize;
    if size > 64 << 20 {
        bail!("packet of {size} bytes");
    }
    let mut data = vec![0u8; size];
    s.read_exact(&mut data)?;
    Ok(Packet { dev, id, data })
}

impl Client {
    pub fn connect(addr: &str, name: &str) -> Result<Client> {
        let stream =
            TcpStream::connect(addr).with_context(|| format!("connecting to OpenRGB at {addr}"))?;
        stream.set_nodelay(true)?;
        let mut reader = stream.try_clone()?;
        let (tx, rx) = channel();
        let list_changed = Arc::new(AtomicBool::new(false));
        let closed = Arc::new(AtomicBool::new(false));
        {
            let list_changed = list_changed.clone();
            let closed = closed.clone();
            thread::spawn(move || {
                loop {
                    match read_packet(&mut reader) {
                        Ok(p) if p.id == PKT_DEVICE_LIST_UPDATED => {
                            list_changed.store(true, Ordering::SeqCst)
                        }
                        Ok(p) => {
                            if tx.send(p).is_err() {
                                break;
                            }
                        }
                        Err(_) => break,
                    }
                }
                closed.store(true, Ordering::SeqCst);
            });
        }
        let mut c = Client {
            stream,
            rx,
            proto: 0,
            list_changed,
            closed,
        };
        c.send(
            0,
            PKT_REQUEST_PROTOCOL_VERSION,
            &CLIENT_PROTOCOL.to_le_bytes(),
        )?;
        // A protocol-0 server never answers; the document says to assume 0 then.
        let server = match c.wait_for(PKT_REQUEST_PROTOCOL_VERSION, Duration::from_secs(2)) {
            Ok(p) if p.data.len() >= 4 => u32::from_le_bytes(p.data[0..4].try_into()?),
            _ => 0,
        };
        c.proto = server.min(CLIENT_PROTOCOL);
        let mut n = name.as_bytes().to_vec();
        n.push(0);
        c.send(0, PKT_SET_CLIENT_NAME, &n)?;
        Ok(c)
    }

    pub fn is_closed(&self) -> bool {
        self.closed.load(Ordering::SeqCst)
    }

    /// True once after the server said its device list changed (hotplug, rescan).
    pub fn take_list_changed(&self) -> bool {
        self.list_changed.swap(false, Ordering::SeqCst)
    }

    fn send(&mut self, dev: u32, id: u32, data: &[u8]) -> Result<()> {
        self.stream
            .write_all(&packet(dev, id, data))
            .context("writing to OpenRGB")
    }

    fn wait_for(&mut self, id: u32, timeout: Duration) -> Result<Packet> {
        let deadline = std::time::Instant::now() + timeout;
        loop {
            let left = deadline.saturating_duration_since(std::time::Instant::now());
            match self.rx.recv_timeout(left) {
                Ok(p) if p.id == id => return Ok(p),
                Ok(_) => continue,
                Err(RecvTimeoutError::Timeout) => bail!("OpenRGB did not answer (packet {id})"),
                Err(RecvTimeoutError::Disconnected) => bail!("OpenRGB closed the connection"),
            }
        }
    }

    pub fn devices(&mut self) -> Result<Vec<Device>> {
        self.send(0, PKT_REQUEST_CONTROLLER_COUNT, &[])?;
        let p = self.wait_for(PKT_REQUEST_CONTROLLER_COUNT, Duration::from_secs(10))?;
        let n = u32::from_le_bytes(
            p.data
                .get(0..4)
                .ok_or_else(|| anyhow!("short count"))?
                .try_into()?,
        );
        let mut out = Vec::new();
        for i in 0..n {
            let req = if self.proto >= 1 {
                self.proto.to_le_bytes().to_vec()
            } else {
                vec![]
            };
            self.send(i, PKT_REQUEST_CONTROLLER_DATA, &req)?;
            let p = self.wait_for(PKT_REQUEST_CONTROLLER_DATA, Duration::from_secs(10))?;
            out.push(parse_device(i, &p.data, self.proto).with_context(|| format!("device {i}"))?);
        }
        Ok(out)
    }

    pub fn update_mode(&mut self, dev: u32, mode_idx: usize, m: &Mode) -> Result<()> {
        let d = updatemode_data(mode_idx, m, self.proto);
        self.send(dev, PKT_UPDATEMODE, &d)
    }

    /// Sets how many LEDs a resizable zone has (ResizeZone: zone index, new size; no
    /// data_size field, per the document).
    pub fn resize_zone(&mut self, dev: u32, zone: usize, size: u32) -> Result<()> {
        let mut d = Vec::with_capacity(8);
        d.extend_from_slice(&(zone as i32).to_le_bytes());
        d.extend_from_slice(&(size as i32).to_le_bytes());
        self.send(dev, PKT_RESIZEZONE, &d)
    }

    pub fn update_leds(&mut self, dev: u32, colors: &[u32]) -> Result<()> {
        let d = updateleds_data(colors);
        self.send(dev, PKT_UPDATELEDS, &d)
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// (zone name, LED count, matrix height x width)
    pub type FakeZone<'a> = (&'a str, u32, Option<(u32, u32)>);

    /// Builds a protocol-5 controller-data block the way the document lays it out.
    pub fn fake_device(kind: i32, name: &str, location: &str, zones: &[FakeZone]) -> Vec<u8> {
        let mut b = Vec::new();
        b.extend_from_slice(&kind.to_le_bytes());
        put_string(&mut b, name);
        put_string(&mut b, "Vendor");
        put_string(&mut b, "A test device");
        put_string(&mut b, "1.0");
        put_string(&mut b, "SERIAL");
        put_string(&mut b, location);
        // modes: Direct (per-LED) and Static (mode-specific)
        b.extend_from_slice(&2u16.to_le_bytes());
        b.extend_from_slice(&1i32.to_le_bytes()); // active: Static
        for (name, flags, cm, ncol) in [
            (
                "Direct",
                MODE_FLAG_HAS_PER_LED_COLOR,
                COLOR_MODE_PER_LED,
                0u16,
            ),
            (
                "Static",
                MODE_FLAG_HAS_MODE_SPECIFIC_COLOR,
                COLOR_MODE_MODE_SPECIFIC,
                1,
            ),
        ] {
            let m = Mode {
                name: name.into(),
                value: 7,
                flags,
                speed_min: 0,
                speed_max: 0,
                brightness_min: 0,
                brightness_max: 100,
                colors_min: ncol as u32,
                colors_max: ncol as u32,
                speed: 0,
                brightness: 100,
                direction: 0,
                color_mode: cm,
                colors: vec![0x0000ff; ncol as usize],
            };
            b.extend_from_slice(&encode_mode(&m, 5));
        }
        b.extend_from_slice(&(zones.len() as u16).to_le_bytes());
        let mut total = 0;
        for (zname, leds, matrix) in zones {
            put_string(&mut b, zname);
            b.extend_from_slice(&(if matrix.is_some() { 2i32 } else { 1 }).to_le_bytes());
            // An addressable header: resizable, 0..500 LEDs.
            let (min, max) = if zname.contains("Header") {
                (0, 500)
            } else {
                (*leds, *leds)
            };
            b.extend_from_slice(&min.to_le_bytes());
            b.extend_from_slice(&max.to_le_bytes());
            b.extend_from_slice(&leds.to_le_bytes());
            match matrix {
                Some((h, w)) => {
                    b.extend_from_slice(&((8 + 4 * h * w) as u16).to_le_bytes());
                    b.extend_from_slice(&h.to_le_bytes());
                    b.extend_from_slice(&w.to_le_bytes());
                    for i in 0..h * w {
                        b.extend_from_slice(&(if i < *leds { i } else { u32::MAX }).to_le_bytes());
                    }
                }
                None => b.extend_from_slice(&0u16.to_le_bytes()),
            }
            b.extend_from_slice(&0u16.to_le_bytes()); // segments
            b.extend_from_slice(&0u32.to_le_bytes()); // zone flags
            total += leds;
        }
        b.extend_from_slice(&(total as u16).to_le_bytes());
        for i in 0..total {
            put_string(&mut b, &format!("LED {i}"));
            b.extend_from_slice(&i.to_le_bytes());
        }
        b.extend_from_slice(&(total as u16).to_le_bytes());
        for _ in 0..total {
            b.extend_from_slice(&0u32.to_le_bytes());
        }
        b.extend_from_slice(&0u16.to_le_bytes()); // display names
        b.extend_from_slice(&0u32.to_le_bytes()); // flags
        let mut out = ((b.len() + 4) as u32).to_le_bytes().to_vec();
        out.extend_from_slice(&b);
        out
    }

    #[test]
    fn parses_a_protocol_5_device() {
        let data = fake_device(
            5,
            "Test Keyboard",
            "HID: /dev/hidraw3",
            &[("Keyboard", 6, Some((2, 3))), ("Logo", 1, None)],
        );
        let d = parse_device(0, &data, 5).unwrap();
        assert_eq!(d.kind, "keyboard");
        assert_eq!(d.name, "Test Keyboard");
        assert_eq!(d.leds, 7);
        assert_eq!(d.zones.len(), 2);
        let m = d.zones[0].matrix.as_ref().unwrap();
        assert_eq!((m.height, m.width), (2, 3));
        assert_eq!(d.find_mode("direct"), Some(0));
        assert_eq!(d.modes[1].colors, vec![0x0000ff]);
        assert!(!d.is_slow_bus());
    }

    #[test]
    fn addressable_headers_are_resizable() {
        let data = fake_device(
            0,
            "Board",
            "HID",
            &[
                ("Aura Mainboard", 2, None),
                ("Addressable RGB Header 1", 0, None),
            ],
        );
        let d = parse_device(0, &data, 5).unwrap();
        assert!(!d.zones[0].resizable);
        assert!(d.zones[1].resizable && d.zones[1].leds == 0 && d.zones[1].leds_max == 500);
        assert_eq!(d.leds, 2);
    }

    #[test]
    fn a_mode_round_trips() {
        let data = fake_device(2, "GPU", "I2C: NVIDIA i2c adapter 1", &[("GPU", 1, None)]);
        let d = parse_device(0, &data, 5).unwrap();
        assert!(d.is_slow_bus());
        let enc = encode_mode(&d.modes[1], 5);
        let back = parse_mode(&mut Reader::new(&enc), 5).unwrap();
        assert_eq!(back.name, "Static");
        assert_eq!(back.value, 7);
        assert_eq!(back.colors, d.modes[1].colors);
    }

    #[test]
    fn packets_are_framed_as_documented() {
        let p = packet(3, PKT_UPDATELEDS, &updateleds_data(&[pack([1, 2, 3])]));
        assert_eq!(&p[0..4], b"ORGB");
        assert_eq!(u32::from_le_bytes(p[4..8].try_into().unwrap()), 3);
        assert_eq!(u32::from_le_bytes(p[8..12].try_into().unwrap()), 1050);
        assert_eq!(u32::from_le_bytes(p[12..16].try_into().unwrap()), 10);
        // data_size counts itself
        assert_eq!(u32::from_le_bytes(p[16..20].try_into().unwrap()), 10);
        assert_eq!(&p[22..26], &[1, 2, 3, 0]);
        assert_eq!(unpack(pack([9, 8, 7])), [9, 8, 7]);
    }

    #[test]
    fn rejects_a_truncated_device() {
        let mut data = fake_device(6, "Mouse", "HID", &[("Mouse", 3, None)]);
        data.truncate(data.len() - 30);
        let e = parse_device(0, &data, 5).unwrap_err().to_string();
        assert!(e.contains("ends early"), "{e}");
    }
}
