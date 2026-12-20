// One process, one shared activity connection, and short-lived popup connections.
// Standard input/output contain newline-delimited JSON. Socket destinations,
// WebSocket actions and message types are all chosen here, never by the daemon.
mod details;
mod quick;
#[cfg(test)]
mod tests;
mod traffic;

use details::{Focus, Policies, Watch};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
    fs::File,
    io::{self, BufWriter, ErrorKind, Read, Write},
    net::TcpStream,
    os::fd::{AsFd, AsRawFd},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use traffic::Activity;
use tungstenite::{
    client::{client_with_config, IntoClientRequest},
    protocol::WebSocketConfig,
    Error, HandshakeError, Message, WebSocket,
};

const MAX_INT: u64 = (1 << 53) - 1;
const WINDOW: u64 = 300;
const MAX_FRAME: usize = 4 * 1024 * 1024;
const MAX_COMMAND: usize = 16384;
const MAX_CHANNELS: usize = 6;
const SECOND: Duration = Duration::from_secs(1);
const HEARTBEAT: Duration = Duration::from_secs(10);

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[derive(Serialize)]
struct Frame<T> {
    channel: u32,
    status: &'static str,
    #[serde(flatten)]
    body: T,
}
fn write_frame(
    out: &mut impl Write,
    channel: u32,
    status: &'static str,
    body: impl Serialize,
) -> io::Result<()> {
    serde_json::to_writer(
        &mut *out,
        &Frame {
            channel,
            status,
            body,
        },
    )?;
    out.write_all(b"\n")?;
    out.flush()
}

fn connect() -> Result<WebSocket<TcpStream>, &'static str> {
    let timeout = Duration::from_secs(2);
    let addr = ([127, 0, 0, 1], 3031).into();
    let socket = TcpStream::connect_timeout(&addr, timeout).map_err(|_| "offline")?;
    socket
        .set_read_timeout(Some(timeout))
        .map_err(|_| "offline")?;
    socket
        .set_write_timeout(Some(timeout))
        .map_err(|_| "offline")?;
    let mut request = "ws://127.0.0.1:3031/stream"
        .into_client_request()
        .map_err(|_| "offline")?;
    request.headers_mut().insert(
        "Origin",
        tungstenite::http::HeaderValue::from_static("http://127.0.0.1:3031"),
    );
    let config = WebSocketConfig::default()
        .read_buffer_size(16384)
        .write_buffer_size(4096)
        .max_write_buffer_size(65536)
        .max_frame_size(Some(MAX_FRAME))
        .max_message_size(Some(MAX_FRAME));
    let (ws, _) = match client_with_config(request, socket, Some(config)) {
        Ok(pair) => pair,
        Err(HandshakeError::Failure(Error::Http(resp)))
            if matches!(resp.status().as_u16(), 401 | 403) =>
        {
            return Err("restricted")
        }
        Err(_) => return Err("offline"),
    };
    ws.get_ref().set_nonblocking(true).map_err(|_| "offline")?;
    Ok(ws)
}

enum View {
    Activity(Box<Activity>),
    Focus(Focus),
    Watch(Box<Watch>),
    Policies(Policies),
}
impl View {
    fn receive(&mut self, text: &str, stamp: u64) -> bool {
        match self {
            Self::Activity(a) => a.receive(text, stamp),
            Self::Focus(f) => f.receive(text, stamp),
            Self::Watch(w) => w.receive(text, stamp),
            Self::Policies(p) => p.receive(text),
        }
    }
    fn actions(&mut self, cmd: &Value, stamp: u64) -> Vec<Value> {
        match self {
            Self::Activity(a) => a.action(cmd).into_iter().collect(),
            Self::Focus(f) => f.action(cmd, stamp),
            Self::Watch(_) => vec![],
            Self::Policies(p) => p.action(cmd).into_iter().collect(),
        }
    }
}

struct Channel {
    id: u32,
    socket: WebSocket<TcpStream>,
    view: View,
    initial_deadline: Option<Instant>,
    tick: Option<Instant>,
    heartbeat: Instant,
    awaiting_pong: bool,
}

impl Channel {
    fn open(id: u32, view: View) -> Result<Self, &'static str> {
        let mut socket = connect()?;
        let at = Instant::now();
        let (tick, first) = match &view {
            View::Activity(_) => (Some(at + SECOND), None),
            View::Focus(f) => (Some(at + 5 * SECOND), Some(f.select_time(now()))),
            View::Watch(w) => (Some(at + 5 * SECOND), Some(w.window(now()))),
            View::Policies(_) => (None, Some(json!({"action":"setSection","section":"rules"}))),
        };
        if let Some(action) = first {
            socket
                .send(Message::text(action.to_string()))
                .map_err(|_| "offline")?;
        }
        Ok(Self {
            id,
            socket,
            view,
            tick,
            initial_deadline: Some(at + 7 * SECOND),
            heartbeat: at + HEARTBEAT,
            awaiting_pong: false,
        })
    }
    fn send(&mut self, action: Value) -> Result<(), ()> {
        self.socket
            .send(Message::text(action.to_string()))
            .map_err(|_| ())
    }
    fn deadline(&self) -> Instant {
        self.heartbeat
            .min(self.tick.unwrap_or(self.heartbeat))
            .min(self.initial_deadline.unwrap_or(self.heartbeat))
    }
    fn publish(&mut self, out: &mut impl Write) -> Result<(), ()> {
        match &mut self.view {
            View::Watch(w) => {
                let Some(body) = w.snapshot(now()) else {
                    return if self.initial_deadline.is_some() {
                        Ok(())
                    } else {
                        Err(())
                    };
                };
                write_frame(out, self.id, "online", body).map_err(|_| ())?;
            }
            View::Activity(a) => {
                let Some(body) = a.snapshot(now()) else {
                    return Ok(());
                };
                write_frame(out, self.id, "online", body).map_err(|_| ())?;
            }
            View::Focus(f) => {
                let Some(body) = f.snapshot() else {
                    return Ok(());
                };
                write_frame(out, self.id, "online", body).map_err(|_| ())?;
            }
            View::Policies(p) => {
                let Some(body) = p.snapshot() else {
                    return Ok(());
                };
                write_frame(out, self.id, "online", body).map_err(|_| ())?;
            }
        }
        self.initial_deadline = None;
        Ok(())
    }
    // Drain buffered frames before sleeping. Bound work per pass so a very
    // busy stream cannot starve stdin, timers or another screen's popup.
    fn service(&mut self, out: &mut impl Write) -> Result<bool, ()> {
        let mut changed = false;
        let mut more = true;
        for _ in 0..64 {
            match self.socket.read() {
                Ok(Message::Text(data)) => changed |= self.view.receive(&data, now()),
                Ok(Message::Pong(_)) => {
                    self.awaiting_pong = false;
                    self.heartbeat = Instant::now() + HEARTBEAT;
                }
                Ok(Message::Close(_)) => return Err(()),
                Ok(_) => {}
                Err(Error::Io(e)) if e.kind() == ErrorKind::WouldBlock => {
                    more = false;
                    break;
                }
                Err(_) => return Err(()),
            }
        }
        let at = Instant::now();
        if at >= self.heartbeat {
            if self.awaiting_pong {
                return Err(());
            }
            self.socket
                .send(Message::Ping(Default::default()))
                .map_err(|_| ())?;
            self.awaiting_pong = true;
            self.heartbeat = at + 6 * SECOND;
        }
        let due = self.tick.is_some_and(|t| at >= t);
        if matches!(self.view, View::Watch(_)) {
            changed = due || (changed && self.initial_deadline.is_some());
        }
        if due {
            match &mut self.view {
                View::Watch(w) => {
                    self.tick = Some(at + 5 * SECOND);
                    let stamp = now();
                    let window = w.window(stamp);
                    let actions = w.expand(stamp);
                    self.send(window)?;
                    for action in actions {
                        self.send(action)?;
                    }
                }
                View::Activity(_) => {
                    self.tick = Some(at + SECOND);
                    changed = true;
                }
                View::Focus(f) => {
                    self.tick = Some(at + 5 * SECOND);
                    if let Some(action) = f.follow(now()) {
                        self.send(action)?;
                    }
                }
                View::Policies(_) => {}
            }
        }
        if changed {
            self.publish(out)?
        }
        if self.initial_deadline.is_some_and(|d| at >= d) {
            return Err(());
        }
        Ok(more)
    }
}

fn route(channels: &mut Vec<Channel>, out: &mut impl Write, cmd: &Value) -> io::Result<()> {
    let Some(id) = cmd["channel"].as_u64().and_then(|n| u32::try_from(n).ok()) else {
        return Ok(());
    };
    if let Some(pos) = channels.iter().position(|c| c.id == id) {
        if id != 0 && cmd["kind"] == "unsubscribe" {
            channels.swap_remove(pos);
            return Ok(());
        }
        let client = &mut channels[pos];
        if client.initial_deadline.is_some() {
            return Ok(());
        }
        for action in client.view.actions(cmd, now()) {
            if client.send(action).is_err() {
                if id == 0 {
                    return Err(io::Error::from(ErrorKind::BrokenPipe));
                }
                channels.swap_remove(pos);
                return write_frame(out, id, "offline", json!({}));
            }
        }
        if matches!(cmd["kind"].as_str(), Some("app" | "drill" | "back"))
            && matches!(client.view, View::Focus(_))
            || cmd["kind"] == "preview" && matches!(client.view, View::Policies(_))
        {
            client
                .publish(out)
                .map_err(|_| io::Error::from(ErrorKind::BrokenPipe))?;
        }
    } else if id != 0 && cmd["kind"] == "subscribe" {
        if channels.len() >= MAX_CHANNELS {
            return write_frame(out, id, "offline", json!({}));
        }
        let view = match cmd["mode"].as_str() {
            Some("focus") => View::Focus(Focus::default()),
            Some("watch") => View::Watch(Box::default()),
            Some("behavior") => View::Watch(Box::new(Watch::behavioral())),
            Some("policies") => View::Policies(Policies::default()),
            _ => return Ok(()),
        };
        match Channel::open(id, view) {
            Ok(c) => channels.push(c),
            Err(reason) => write_frame(out, id, reason, json!({}))?,
        }
    }
    Ok(())
}

// No polling interval or worker threads. Sleep until stdin, a local socket,
// the next one-second chart tick, or a connection deadline.
fn wait(input: &File, channels: &[Channel], buffered: bool) -> io::Result<bool> {
    let mut fds = [libc::pollfd {
        fd: -1,
        events: libc::POLLIN,
        revents: 0,
    }; MAX_CHANNELS + 1];
    fds[0].fd = input.as_raw_fd();
    let mut deadline = channels[0].deadline();
    for (slot, client) in fds[1..].iter_mut().zip(channels) {
        slot.fd = client.socket.get_ref().as_raw_fd();
        deadline = deadline.min(client.deadline());
    }
    let timeout = if buffered {
        0
    } else {
        deadline
            .saturating_duration_since(Instant::now())
            .as_nanos()
            .div_ceil(1_000_000) as i32
    };
    let count = channels.len() + 1;
    assert!(count <= fds.len());
    // SAFETY: fds is an initialized, exclusively borrowed stack array and
    // the count includes only stdin plus at most MAX_CHANNELS live sockets.
    let result = unsafe { libc::poll(fds.as_mut_ptr(), count as libc::nfds_t, timeout) };
    if result < 0 {
        let err = io::Error::last_os_error();
        if err.kind() != ErrorKind::Interrupted {
            return Err(err);
        }
    }
    Ok(fds[0].revents != 0)
}

fn run() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let primary = match Channel::open(0, View::Activity(Box::new(Activity::new()))) {
        Ok(c) => c,
        Err(status) => return write_frame(&mut out, 0, status, json!({})),
    };
    let mut channels = vec![primary];
    let mut input = File::from(io::stdin().as_fd().try_clone_to_owned()?);
    let mut buffer = [0; 4096];
    let mut line = Vec::with_capacity(512);
    loop {
        let mut more = false;
        for i in (0..channels.len()).rev() {
            match channels[i].service(&mut out) {
                Ok(b) => more |= b,
                Err(()) if i == 0 => return Ok(()),
                Err(()) => {
                    let removed = channels.swap_remove(i);
                    write_frame(&mut out, removed.id, "offline", json!({}))?;
                }
            }
        }
        if !wait(&input, &channels, more)? {
            continue;
        }
        let n = input.read(&mut buffer)?;
        if n == 0 {
            return Ok(());
        }
        for &byte in &buffer[..n] {
            if byte == b'\n' {
                if let Ok(cmd) = serde_json::from_slice::<Value>(&line) {
                    route(&mut channels, &mut out, &cmd)?;
                }
                line.clear();
            } else if line.len() >= MAX_COMMAND {
                return Ok(());
            } else {
                line.push(byte)
            }
        }
    }
}

fn main() {
    if std::env::args_os()
        .nth(1)
        .is_some_and(|arg| arg == "--version")
    {
        // build.sh stamps a hash of the backend source, see source-hash.sh.
        let source = option_env!("SNITCH_SOURCE").unwrap_or("unstamped");
        println!("snitch-bridge {} {source}", env!("CARGO_PKG_VERSION"));
        return;
    }
    // Don't log traffic, policy contents or protocol errors to the shell.
    if run().is_err() {
        std::process::exit(1)
    }
}
