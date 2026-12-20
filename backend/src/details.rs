// Popup views are separate local subscriptions, so selecting a time window or
// switching to Rules doesn't change the live chart or the browser's saved scope.
use crate::{quick, MAX_INT, WINDOW};
use serde::Deserialize;
use serde_json::{json, value::RawValue, Value};
use std::collections::{BTreeMap, HashSet};

const ROW_LIMIT: usize = 4096;
const POLICY_LIMIT: usize = 256;

fn label(value: &Value, limit: usize) -> String {
    value
        .as_str()
        .unwrap_or("")
        .chars()
        .take(limit)
        .filter(|c| {
            !c.is_control()
                && !matches!(c,
            '\u{ad}'|'\u{61c}'|'\u{200b}'..='\u{200f}'|'\u{2028}'..='\u{202e}'|
            '\u{2060}'..='\u{206f}'|'\u{feff}')
        })
        .collect::<String>()
        .trim()
        .to_owned()
}
fn number(v: &Value) -> u64 {
    v.as_u64().filter(|&n| n <= MAX_INT).unwrap_or(0)
}
fn id(v: &Value) -> Option<i64> {
    v.as_i64()
        .filter(|&n| (i32::MIN as i64..=MAX_INT as i64).contains(&n))
}
fn items(v: &Value) -> impl Iterator<Item = &Value> {
    v.as_array().into_iter().flatten().take(ROW_LIMIT)
}
fn peer_ip(s: &str) -> Option<String> {
    s.parse::<std::net::IpAddr>().ok().map(|ip| ip.to_string())
}

// Ignore large unrelated payloads, in particular the UI's localization
// catalog. Only materialize operations for this view.
fn operations<'a>(text: &'a str, accepted: &'a [&str]) -> impl Iterator<Item = Value> + 'a {
    #[derive(Deserialize)]
    struct Tag<'t> {
        update: &'t str,
    }
    serde_json::from_str::<Vec<&RawValue>>(text)
        .ok()
        .filter(|v| v.len() <= 2048)
        .into_iter()
        .flatten()
        .filter_map(move |raw| {
            let op = serde_json::from_str::<Tag>(raw.get()).ok()?;
            if !accepted.contains(&op.update) {
                return None;
            }
            serde_json::from_str(raw.get()).ok()
        })
}

struct Row {
    id: i64,
    depth: u64,
    name: String,
    // Only intact destination labels are eligible for a local list hint.
    // Rules and model assessments still require the selected inspector.
    indicator: Option<String>,
    identity: Option<String>,
    expanded: bool,
    leaf: bool,
    more: bool,
    rx: u64,
    tx: u64,
    blocked: u64,
    allowed: u64,
}
impl Row {
    fn read(v: &Value) -> Option<Self> {
        let mut row = Self {
            id: id(&v["id"])?,
            depth: v["indentationLevel"].as_u64().filter(|&d| d <= 8)?,
            name: String::new(),
            indicator: None,
            identity: None,
            expanded: v["isExpanded"] == true,
            leaf: v["isLeaf"] == true,
            more: v["isMoreItems"] == true,
            rx: 0,
            tx: 0,
            blocked: 0,
            allowed: 0,
        };
        row.title(&v["title"]);
        row.update(&v["statistics"]);
        Some(row)
    }
    fn title(&mut self, title: &Value) {
        self.name = label(title, 96);
        self.indicator = title
            .as_str()
            .filter(|s| self.depth > 0 && *s == self.name)
            .and_then(|s| quick::dns(s).or_else(|| peer_ip(s)));
    }
    fn update(&mut self, v: &Value) {
        self.rx = number(&v["bytesReceived"]);
        self.tx = number(&v["bytesSent"]);
        self.blocked = number(&v["lastBlocked"]);
        self.allowed = number(&v["lastAllowed"]);
    }
    fn total(&self) -> u64 {
        self.rx + self.tx
    }
}

fn rule_fields(r: &Value, key: i64, disabled: bool) -> Value {
    let p = &r["remotePattern"];
    let port = r["port"]
        .as_str()
        .and_then(quick::port)
        .unwrap_or_else(|| label(&r["port"], 48));
    json!({"id":key,"disabled":disabled,"action":r["action"],
            "name":label(&r["primaryExecutable"],240),"via":label(&r["viaExecutable"],240),
            "remote":label(&p["value"],253),"scope":label(&p["type"],24),
            "port":port,"direction":number(&r["direction"]),"protocol":number(&r["protocol"])})
}

// The inspector orders covering matches from lowest to highest precedence.
// Related matches only cover a subset of the selection.
fn decision(op: &Value) -> Option<Value> {
    let default = op["defaultAction"]
        .as_str()
        .filter(|s| matches!(*s, "allow" | "deny"))?;
    let covering = op["coveringRules"].as_array()?;
    if covering.len() > ROW_LIMIT {
        return None;
    }
    let related = op["relatedRules"].as_array().is_some_and(|v| !v.is_empty());
    let mut result = json!({"kind":"default","action":default});
    for entry in covering.iter().rev() {
        if entry["isDisabled"].as_bool()? {
            continue;
        }
        result = match entry["type"].as_str()? {
            "rule" if matches!(entry["action"].as_str(), Some("allow" | "deny")) => {
                let key = id(&entry["id"])?;
                json!({"kind":"rule", "action":entry["action"], "rule":rule_fields(entry,key,false)})
            }
            "blocklist" => {
                let names: Vec<_> = items(&entry["blocklists"])
                    .take(3)
                    .map(|v| label(&v[1], 96))
                    .filter(|s| !s.is_empty())
                    .collect();
                let value = label(&entry["value"], 253);
                if value.is_empty() {
                    return None;
                }
                json!({"kind":"blocklist","action":"deny","names":names,"value":value})
            }
            _ => return None,
        };
        break;
    }
    result["related"] = json!(related);
    Some(result)
}

#[derive(Default)]
pub struct Focus {
    rows: Vec<Row>,
    trail: Vec<i64>,
    inspector: Option<Value>,
    // A chart column under the pointer, as inclusive seconds. The newest
    // column is still filling, so it can be shorter than five seconds.
    focus: Option<(u64, u64)>,
    period: Option<(u64, u64)>,
    blocks: u64,
}
impl Focus {
    // Resolve the actual executable and peer from the selected connection.
    // A title may be abbreviated, localized or shared by several processes.
    fn inspect(&mut self, op: &Value) {
        if self.trail.is_empty() || id(&op["row"]) != self.trail.last().copied() {
            return;
        }
        let executable = |key: &str| op[key].as_str().filter(|s| quick::path(s));
        let name = executable("primaryExecutable");
        let via = executable("viaExecutable");
        let valid_app = name.is_some() && (op["viaExecutable"].is_null() || via.is_some());
        let remote = &op["remoteName"];
        let dns = remote["value"].as_str().and_then(quick::dns);
        let ip = op["ipAddress"].as_str().and_then(peer_ip);
        // Inspectors use IP protocol numbers. Rules use a different bit mask.
        let protocol = match op["protocol"].as_u64() {
            Some(6) => Some(2),
            Some(17) => Some(4),
            Some(132) => Some(8),
            Some(1 | 58) => Some(1),
            _ => None,
        };
        let port = op["port"].as_u64().filter(|p| (1..=65535).contains(p));
        let prefer_ip = ip.is_some()
            && id(&op["row"])
                .and_then(|k| self.position(k))
                .and_then(|i| quick::address(&self.rows[i].name))
                == ip;
        self.inspector = Some(
            json!({"row":op["row"],"name":name,"via":via,"validApp":valid_app,
            "decision":decision(op),"dns":dns,"domain":remote["type"]=="domain","ip":ip,"preferIp":prefer_ip,
            "observedProtocol":protocol,"observedPort":port,
            "direction":op["isInbound"].as_bool().map(|b| if b {2} else {1})}),
        );
    }
    fn children(&self) -> &[Row] {
        let Some(pos) = self.trail.last().and_then(|k| self.position(*k)) else {
            return &[];
        };
        let tail = &self.rows[pos + 1..];
        &tail[..tail
            .iter()
            .take_while(|r| r.depth > self.rows[pos].depth)
            .count()]
    }
    pub fn select_time(&self, now: u64) -> Value {
        let (start, end) = self.focus.unwrap_or_else(|| {
            let end = now.saturating_sub(1);
            (end.saturating_sub(WINDOW - 1), end)
        });
        json!({"action":"setExplicitTimeFilter","startSecs":start,"endInclusiveSecs":end})
    }
    pub fn follow(&self, now: u64) -> Option<Value> {
        self.focus.is_none().then(|| self.select_time(now))
    }
    fn position(&self, key: i64) -> Option<usize> {
        self.rows.iter().position(|r| r.id == key)
    }
    fn after(&self, target: &Value) -> usize {
        if target.is_null() {
            return 0;
        }
        id(target)
            .and_then(|k| self.position(k))
            .map_or(self.rows.len(), |n| n + 1)
    }
    fn insert(&mut self, op: &Value) {
        let mut keys = HashSet::new();
        let batch: Vec<_> = items(&op["rows"])
            .filter_map(Row::read)
            .filter(|r| keys.insert(r.id))
            .collect();
        // A replacement can reuse a row id. Never carry the old peer into
        // its warning or Quick Block form.
        if self.trail.last().is_some_and(|key| keys.contains(key)) {
            self.inspector = None;
        }
        self.rows.retain(|r| !keys.contains(&r.id));
        let pos = self.after(&op["afterId"]);
        self.rows.splice(pos..pos, batch);
        self.rows.truncate(ROW_LIMIT);
    }
    fn rearrange(&mut self, op: &Value) {
        let (Some(a), Some(b)) = (
            id(&op["startId"]).and_then(|k| self.position(k)),
            id(&op["endId"]).and_then(|k| self.position(k)),
        ) else {
            return;
        };
        if a > b {
            return;
        }
        let moved: Vec<_> = self.rows.drain(a..=b).collect();
        if op["update"] == "removeConnectionRows" {
            if moved.iter().any(|r| Some(&r.id) == self.trail.last()) {
                self.inspector = None;
            }
        } else {
            let pos = self.after(&op["targetId"]);
            self.rows.splice(pos..pos, moved);
        }
    }
    fn update(&mut self, op: &Value) {
        let positions: std::collections::HashMap<_, _> = self
            .rows
            .iter()
            .enumerate()
            .map(|(i, r)| (r.id, i))
            .collect();
        for v in items(&op["rows"]) {
            if let Some(&index) = id(&v["id"]).and_then(|key| positions.get(&key)) {
                let row = &mut self.rows[index];
                if v["title"].is_string() {
                    if row.name != label(&v["title"], 96) {
                        row.identity = None;
                    }
                    if self.trail.last() == Some(&row.id) && row.name != label(&v["title"], 96) {
                        self.inspector = None;
                    }
                    row.title(&v["title"]);
                }
                if let Some(b) = v["isExpanded"].as_bool() {
                    row.expanded = b
                }
            }
        }
        for v in items(&op["statistics"]) {
            if let Some(&index) = id(&v["id"]).and_then(|key| positions.get(&key)) {
                self.rows[index].update(&v["statistics"]);
            }
        }
    }
    fn history(&mut self, data: &Value, now: u64) {
        let (Some(start), Some(counts)) =
            (data["startTime"].as_u64(), data["blockCount"].as_array())
        else {
            return;
        };
        let n = counts.len() as u64;
        let width = self.focus.map_or(WINDOW, |(start, end)| end - start + 1);
        if data["timeQuantum"] != 1
            || n != width
            || start > now
            || start < now.saturating_sub(WINDOW + 10)
        {
            return;
        }
        let end = start + n - 1;
        if end > now || self.focus.is_some_and(|focus| focus != (start, end)) {
            return;
        }
        self.period = Some((start, end));
        self.blocks = counts.iter().map(number).sum();
    }
    pub fn receive(&mut self, text: &str, now: u64) -> bool {
        let mut changed = false;
        for op in operations(
            text,
            &[
                "setTrafficData",
                "setInspector",
                "clearConnectionRows",
                "insertConnectionRows",
                "removeConnectionRows",
                "moveConnectionRows",
                "moveConnetionRows",
                "updateConnectionRows",
            ],
        ) {
            match op["update"].as_str().unwrap_or("") {
                "setTrafficData" => self.history(&op["data"], now),
                "setInspector" => self.inspect(&op),
                "clearConnectionRows" => {
                    self.rows.clear();
                    self.inspector = None;
                }
                "insertConnectionRows" => self.insert(&op),
                "updateConnectionRows" => self.update(&op),
                // Little Snitch 1.1 spells this "moveConnetionRows" on the wire.
                _ => self.rearrange(&op),
            }
            changed = true;
        }
        changed && self.period.is_some()
    }
    pub fn action(&mut self, cmd: &Value, now: u64) -> Vec<Value> {
        if self.period.is_none() {
            return vec![];
        }
        match cmd["kind"].as_str() {
            Some("focus") => {
                let recent = now.saturating_sub(WINDOW)..=now;
                match (cmd["start"].as_u64(), cmd["end"].as_u64()) {
                    (_, Some(0)) => self.focus = None,
                    (Some(start), Some(end))
                        if start <= end
                            && end - start < 5
                            && recent.contains(&start)
                            && recent.contains(&end) =>
                    {
                        self.focus = Some((start, end))
                    }
                    _ => return vec![],
                }
                vec![self.select_time(now)]
            }
            Some("app" | "drill" | "back") => {
                let old = self.trail.last().copied();
                if cmd["kind"] == "back" {
                    self.trail.pop();
                } else if cmd["kind"] == "drill" {
                    let Some(key) = id(&cmd["id"]).filter(|&key| {
                        key > 0
                            && self.children().iter().any(|r| {
                                r.depth == self.trail.len() as u64 && !r.more && r.id == key
                            })
                    }) else {
                        return vec![];
                    };
                    self.trail.push(key);
                } else {
                    let key = if cmd.get("id") == Some(&Value::Null) {
                        None
                    } else if let Some(k) = id(&cmd["id"]).filter(|&k| {
                        k > 0
                            && self
                                .rows
                                .iter()
                                .any(|r| r.id == k && r.depth == 0 && !r.more)
                    }) {
                        Some(k)
                    } else {
                        return vec![];
                    };
                    self.trail = key.into_iter().collect();
                }
                self.inspector = None;
                let mut actions = vec![];
                if let Some(prev) = old.and_then(|k| self.position(k)).map(|i| &self.rows[i]) {
                    if prev.expanded && !self.trail.contains(&prev.id) {
                        actions.push(json!({"action":"toggleDisclosure","id":prev.id}));
                    }
                }
                if let Some(row) = self
                    .trail
                    .last()
                    .and_then(|k| self.position(*k))
                    .map(|i| &self.rows[i])
                {
                    actions.push(json!({"action":"selectRow","id":row.id}));
                    if !row.expanded && !row.leaf {
                        actions.push(json!({"action":"toggleDisclosure","id":row.id}));
                    }
                }
                actions
            }
            _ => vec![],
        }
    }
    pub fn snapshot(&self) -> Option<Value> {
        let (start, end) = self.period?;
        let mut apps = vec![];
        let mut denied = vec![];
        let mut recent = vec![];
        let selected = self
            .trail
            .last()
            .and_then(|k| self.position(*k))
            .map(|i| &self.rows[i]);
        let hosts: Vec<_> = self
            .children()
            .iter()
            .filter(|r| r.depth == self.trail.len() as u64 && !r.more && !r.name.is_empty())
            .collect();
        let latest = |r: &Row| r.allowed.max(r.blocked);
        let blocked = |r: &Row| {
            if (start..=end).contains(&r.blocked) {
                r.blocked
            } else {
                0
            }
        };
        for row in &self.rows {
            if row.name.is_empty() || row.more {
                continue;
            }
            if row.depth == 0 {
                if row.total() > 0 || (start..=end).contains(&latest(row)) {
                    recent.push(row);
                }
                if row.total() > 0 {
                    apps.push(row)
                }
                if blocked(row) > 0 {
                    denied.push(row)
                }
            }
        }
        let list = |mut rows: Vec<&Row>, limit: usize, rank: &dyn Fn(&Row) -> u64| {
            rows.sort_by_cached_key(|r| std::cmp::Reverse((rank(r), r.total())));
            rows.into_iter()
                .take(limit)
                .map(|r| {
                    json!({"id":r.id,"name":r.name,"indicator":r.indicator,"rx":r.rx,
                "tx":r.tx,"total":r.total(),"at":blocked(r),"last":latest(r)})
                })
                .collect::<Vec<_>>()
        };
        let inspector = selected.and_then(|r| {
            let mut value = self
                .inspector
                .as_ref()
                .filter(|v| id(&v["row"]) == Some(r.id))?
                .clone();
            value["blocked"] = json!(blocked(r) > 0);
            value["allowed"] = json!((start..=end).contains(&r.allowed));
            Some(value)
        });
        Some(
            json!({"start":start,"end":end,"apps":list(apps,5,&Row::total),"denied":list(denied,8,&blocked),
            "recent":list(recent,48,&latest),"hosts":list(hosts,32,&latest),"selected":self.trail.first(),
            "depth":self.trail.len(),"current":selected.map(|r| &r.name),"row":selected.map(|r|r.id),
            "inspector":inspector,
            "blocked":self.blocks}),
        )
    }
}

// A separate connection tree keeps the background observer independent of
// popup selection, time range and policy edits. Never expand "more" rows.
#[derive(Default)]
pub struct Watch {
    tree: Focus,
    requested: BTreeMap<i64, u64>,
    learning: Option<Baseline>,
}

#[derive(Default)]
struct Baseline {
    since: u64,
    // First observation of each (executable chain, destination) pair.
    known: BTreeMap<(String, String), u64>,
    pending: BTreeMap<i64, u64>,
}

impl Baseline {
    fn learn(&mut self, stamp: u64, app: &Row, name: &str, last: u64) -> Option<Value> {
        let identity = app.identity.as_ref()?;
        let key = (identity.clone(), name.to_string());
        if self.known.contains_key(&key) {
            return None;
        }
        if self.known.len() >= 2048 {
            let oldest = self.known.iter().min_by_key(|entry| entry.1)?.0.clone();
            self.known.remove(&oldest);
        }
        let recent = last > self.since + 30 && last > stamp.saturating_sub(60);
        self.known
            .insert(key, if recent { stamp } else { self.since });
        if !recent {
            return None;
        }
        let count = self
            .known
            .iter()
            .filter(|((app, _), at)| {
                app == identity && **at > self.since && **at > stamp.saturating_sub(60)
            })
            .count();
        let kind = if count == 8 { "burst" } else { "firstSeen" };
        Some(json!({"kind":kind,"app":app.name,"root":app.id,"name":name}))
    }
}

impl Watch {
    pub fn behavioral() -> Self {
        Self {
            learning: Some(Baseline::default()),
            ..Self::default()
        }
    }

    pub fn receive(&mut self, text: &str, stamp: u64) -> bool {
        let changed = self.tree.receive(text, stamp);
        if let Some(baseline) = &mut self.learning {
            for op in operations(text, &["setInspector"]) {
                let Some(key) = id(&op["row"]) else { continue };
                if !baseline.pending.contains_key(&key) {
                    continue;
                }
                let Some(row) = self
                    .tree
                    .rows
                    .iter_mut()
                    .find(|r| r.depth == 0 && r.id == key)
                else {
                    continue;
                };
                let Some(path) = op["primaryExecutable"].as_str().filter(|s| quick::path(s)) else {
                    continue;
                };
                let via = &op["viaExecutable"];
                if via.is_null() || via.as_str().is_some_and(quick::path) {
                    baseline.pending.remove(&key);
                    row.identity = Some(json!([path, via]).to_string());
                }
            }
        }
        changed
    }

    pub fn window(&self, stamp: u64) -> Value {
        self.tree.select_time(stamp)
    }

    pub fn expand(&mut self, stamp: u64) -> Vec<Value> {
        self.requested.retain(|_, at| at.saturating_add(30) > stamp);
        let mut actions = Vec::new();
        let mut subrows = 0;
        let mut budget = 48;
        if let Some(baseline) = &mut self.learning {
            baseline.pending.retain(|_, at| *at + 30 > stamp);
        }
        for row in &self.tree.rows {
            if actions.len() >= 12 {
                break;
            }
            if row.depth == 0 {
                if budget == 0 {
                    break;
                }
                budget -= 1;
                if let Some(baseline) = &mut self.learning {
                    if row.identity.is_none()
                        && row.id > 0
                        && !row.more
                        && !baseline.pending.contains_key(&row.id)
                        && actions.len() < 8
                    {
                        actions.push(json!({"action":"selectRow","id":row.id}));
                        baseline.pending.insert(row.id, stamp);
                    }
                }
            }
            if row.expanded
                || row.leaf
                || row.more
                || row.id <= 0
                || row.depth >= 3
                || row.allowed.max(row.blocked) < stamp.saturating_sub(WINDOW)
                || self.requested.contains_key(&row.id)
            {
                continue;
            }
            if row.depth == 0 || subrows < 4 {
                self.requested.insert(row.id, stamp);
                if row.depth != 0 {
                    subrows += 1;
                }
                actions.push(json!({"action":"toggleDisclosure","id":row.id}));
            }
            if actions.len() == 12 {
                break;
            }
        }
        actions
    }

    pub fn snapshot(&mut self, stamp: u64) -> Option<Value> {
        let (start, end) = self.tree.period?;
        if end.saturating_add(15) < stamp {
            return None;
        }
        let mut app = None;
        let mut peers = Vec::new();
        for row in &self.tree.rows {
            if row.depth == 0 {
                app = (row.id > 0 && !row.more && !row.name.is_empty()).then_some(row);
                continue;
            }
            let (Some(root), Some(name)) = (app, &row.indicator) else {
                continue;
            };
            let last = row.allowed.max(row.blocked);
            if !row.more && (start..=stamp).contains(&last) {
                peers.push((last, root, name));
            }
        }
        peers.sort_by_key(|p| std::cmp::Reverse(p.0));
        let mut seen = HashSet::new();
        let mut events = Vec::new();
        if let Some(b) = &mut self.learning {
            if b.since == 0 || b.since > stamp {
                *b = Baseline {
                    since: stamp,
                    ..Default::default()
                };
            }
        }
        let rows: Vec<_> = peers
            .into_iter()
            .filter(|(_, app, name)| seen.insert((app.id, *name)))
            .take(128)
            .map(|(last, app, name)| {
                if let Some(e) = self
                    .learning
                    .as_mut()
                    .and_then(|b| b.learn(stamp, app, name, last))
                {
                    events.push(e);
                }
                json!({"app":app.name,"root":app.id,"name":name,"last":last})
            })
            .collect();
        Some(json!({"peers":rows,"stamp":stamp,"events":events,
            "learned":self.learning.as_ref().map_or(0, |b| b.known.len()),
            "learning":self.learning.as_ref().is_some_and(|b| stamp < b.since + 30)}))
    }
}

#[derive(Default)]
pub struct Policies {
    rules: BTreeMap<i64, Value>,
    lists: BTreeMap<i64, Value>,
    ready: bool,
    // More entries than the popup keeps. Only a complete list from the daemon
    // clears this: the entries left out are unknown.
    rules_truncated: bool,
    lists_truncated: bool,
    review: Option<Value>,
    reviewed: Option<Value>,
}
impl Policies {
    fn rule(&mut self, r: &Value) {
        let (Some(key), Some(disabled)) = (id(&r["id"]), r["isDisabled"].as_bool()) else {
            return;
        };
        if !matches!(r["action"].as_str(), Some("allow" | "deny")) {
            return;
        }
        let mut row = rule_fields(r, key, disabled);
        row["until"] = json!(quick::expiry(&r["lifetime"]));
        row["quick"] = Value::Bool(quick::owned(r, &row));
        self.rules.insert(key, row);
    }
    pub fn receive(&mut self, text: &str) -> bool {
        let mut changed = false;
        for op in operations(text, &["setBlocklists", "setRules", "updateRules"]) {
            if op["update"] == "setBlocklists" {
                self.lists.clear();
                self.lists_truncated = false;
                for b in items(&op["blocklists"]) {
                    if self.lists.len() == POLICY_LIMIT {
                        self.lists_truncated = true;
                        break;
                    }
                    let (Some(key), Some(disabled)) = (id(&b["id"]), b["disabled"].as_bool())
                    else {
                        continue;
                    };
                    let name = label(&b["name"], 96);
                    if key > 0 && !name.is_empty() {
                        self.lists
                            .insert(key, json!({"id":key,"disabled":disabled,"name":name}));
                    }
                }
            } else {
                let replace = op["update"] == "setRules";
                if replace {
                    self.rules.clear();
                    self.rules_truncated = false;
                    self.ready = true;
                }
                for key in items(&op["rulesRemoved"]).filter_map(id) {
                    self.rules.remove(&key);
                }
                for r in items(&op[if replace { "rules" } else { "rulesAdded" }]) {
                    if self.rules.len() == POLICY_LIMIT {
                        self.rules_truncated = true;
                        break;
                    }
                    self.rule(r)
                }
            }
            changed = true;
        }
        self.ready && changed
    }
    pub fn snapshot(&mut self) -> Option<Value> {
        self.ready.then(|| {
            json!({"rules":self.rules.values().rev().collect::<Vec<_>>(),
            "lists":self.lists.values().collect::<Vec<_>>(),"truncated":self.rules_truncated,
            "listsTruncated":self.lists_truncated,"review":self.review.take()})
        })
    }
    fn validate(&self, item: &Value, now: u64) -> Result<Value, &'static str> {
        let draft = quick::validate(item)?;
        if self.rules_truncated || self.rules.len() >= POLICY_LIMIT {
            return Err("tooManyRules");
        }
        if self.rules.values().any(|r| {
            quick::matches(r, &draft)
                && !matches!(r["until"].as_u64(), Some(t) if t > 0 && t <= now)
        }) {
            return Err("duplicate");
        }
        Ok(draft)
    }
    pub fn action(&mut self, cmd: &Value) -> Option<Value> {
        self.action_at(cmd, crate::now())
    }
    pub fn action_at(&mut self, cmd: &Value, now: u64) -> Option<Value> {
        let item = &cmd["item"];
        if !self.ready {
            return None;
        }
        match cmd["kind"].as_str()? {
            "preview" => {
                self.review = Some(match self.validate(item, now) {
                    Ok(mut draft) => {
                        let duration = draft["duration"].as_u64()?;
                        draft["until"] = json!(if duration == 0 {
                            0
                        } else {
                            now.checked_add(duration)?
                        });
                        json!({"item":draft})
                    }
                    Err(message) => json!({"error":message}),
                });
                self.reviewed = self.review.as_ref().and_then(|r| r.get("item")).cloned();
                return None;
            }
            "create" => {
                let review = self.reviewed.take()?;
                let until = review["until"].as_u64()?;
                let duration = review["duration"].as_u64()?;
                let valid = if duration == 0 {
                    until == 0
                } else {
                    until > now && until - now <= duration
                };
                return (review == *item && valid && self.validate(item, now).is_ok())
                    .then(|| quick::add(item, now));
            }
            _ => {}
        }
        let key = id(&item["id"])?;
        // Require the exact confirmed row, including its previous state.
        if key <= 0 {
            return None;
        }
        let disabled = !item["disabled"].as_bool()?;
        match cmd["kind"].as_str()? {
            "remove"
                if !self.rules_truncated
                    && item["quick"] == true
                    && self.rules.get(&key) == Some(item) =>
            {
                Some(json!({"action":"deleteRules","ruleIds":[key]}))
            }
            "rule" if self.rules.get(&key) == Some(item) => {
                Some(json!({"action":"setRuleDisabled","ruleId":key,"isDisabled":disabled}))
            }
            "list" if self.lists.get(&key) == Some(item) => Some(
                json!({"action":"setBlocklistDisabled","blocklistId":key,"isDisabled":disabled}),
            ),
            _ => None,
        }
    }
}
