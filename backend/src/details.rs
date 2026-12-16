// Popup views are separate local subscriptions, so selecting a time window or
// switching to Rules doesn't change the live chart or the browser's saved scope.
use crate::{MAX_INT, WINDOW};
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

// Ignore large unrelated payloads, in particular the UI's localization
// catalog and connection inspector. Only materialize operations for this view.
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
    expanded: bool,
    more: bool,
    rx: u64,
    tx: u64,
    blocked: u64,
}
impl Row {
    fn read(v: &Value) -> Option<Self> {
        let mut row = Self {
            id: id(&v["id"])?,
            depth: v["indentationLevel"].as_u64().filter(|&d| d <= 8)?,
            name: label(&v["title"], 96),
            expanded: v["isExpanded"] == true,
            more: v["isMoreItems"] == true,
            rx: 0,
            tx: 0,
            blocked: 0,
        };
        row.update(&v["statistics"]);
        Some(row)
    }
    fn update(&mut self, v: &Value) {
        self.rx = number(&v["bytesReceived"]);
        self.tx = number(&v["bytesSent"]);
        self.blocked = number(&v["lastBlocked"]);
    }
    fn total(&self) -> u64 {
        self.rx + self.tx
    }
}

#[derive(Default)]
pub struct Focus {
    rows: Vec<Row>,
    selected: Option<i64>,
    focus_end: Option<u64>,
    period: Option<(u64, u64)>,
    blocks: u64,
}
impl Focus {
    pub fn select_time(&self, now: u64) -> Value {
        let end = self.focus_end.unwrap_or_else(|| now.saturating_sub(1));
        let width = if self.focus_end.is_some() { 5 } else { WINDOW };
        json!({"action":"setExplicitTimeFilter","startSecs":end.saturating_sub(width-1),"endInclusiveSecs":end})
    }
    pub fn follow(&self, now: u64) -> Option<Value> {
        self.focus_end.is_none().then(|| self.select_time(now))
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
        if op["update"] != "removeConnectionRows" {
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
                    row.name = label(&v["title"], 96)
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
        let width = if self.focus_end.is_some() { 5 } else { WINDOW };
        if data["timeQuantum"] != 1
            || n != width
            || start > now
            || start < now.saturating_sub(WINDOW + 10)
        {
            return;
        }
        let end = start + n - 1;
        if end > now || self.focus_end.is_some_and(|focus| focus != end) {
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
                "clearConnectionRows" => self.rows.clear(),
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
                match cmd["end"].as_u64() {
                    Some(0) => self.focus_end = None,
                    Some(t) if (now.saturating_sub(WINDOW)..=now).contains(&t) => {
                        self.focus_end = Some(t)
                    }
                    _ => return vec![],
                }
                vec![self.select_time(now)]
            }
            Some("app") => {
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
                let mut actions = vec![];
                for row in &self.rows {
                    if row.depth == 0
                        && ((Some(row.id) == self.selected && self.selected != key && row.expanded)
                            || (Some(row.id) == key && !row.expanded))
                    {
                        actions.push(json!({"action":"toggleDisclosure","id":row.id}));
                    }
                }
                self.selected = key;
                actions
            }
            _ => vec![],
        }
    }
    pub fn snapshot(&self) -> Option<Value> {
        let (start, end) = self.period?;
        let mut apps = vec![];
        let mut denied = vec![];
        let mut hosts = vec![];
        let mut selected = false;
        let blocked = |r: &Row| {
            if (start..=end).contains(&r.blocked) {
                r.blocked
            } else {
                0
            }
        };
        for row in &self.rows {
            if row.depth == 0 {
                selected = Some(row.id) == self.selected
            }
            if row.name.is_empty() || row.more {
                continue;
            }
            if row.depth == 0 {
                if row.total() > 0 {
                    apps.push(row)
                }
                if blocked(row) > 0 {
                    denied.push(row)
                }
            } else if row.depth == 1 && selected {
                hosts.push(row)
            }
        }
        let list = |mut rows: Vec<&Row>, limit: usize, by_time: bool| {
            rows.sort_by_cached_key(|r| {
                std::cmp::Reverse((if by_time { blocked(r) } else { 0 }, r.total()))
            });
            rows.into_iter()
                .take(limit)
                .map(|r| {
                    json!({"id":r.id,"name":r.name,"rx":r.rx,
                "tx":r.tx,"total":r.total(),"at":blocked(r)})
                })
                .collect::<Vec<_>>()
        };
        Some(
            json!({"start":start,"end":end,"apps":list(apps,5,false),"denied":list(denied,8,true),
            "hosts":list(hosts,12,true),"selected":self.selected,"blocked":self.blocks}),
        )
    }
}

#[derive(Default)]
pub struct Policies {
    rules: BTreeMap<i64, Value>,
    lists: BTreeMap<i64, Value>,
    ready: bool,
    truncated: bool,
}
impl Policies {
    fn rule(&mut self, r: &Value) {
        let (Some(key), Some(disabled)) = (id(&r["id"]), r["isDisabled"].as_bool()) else {
            return;
        };
        if !matches!(r["action"].as_str(), Some("allow" | "deny")) {
            return;
        }
        let p = &r["remotePattern"];
        self.rules.insert(key,json!({"id":key,"disabled":disabled,"action":r["action"],
            "name":label(&r["primaryExecutable"],240),"via":label(&r["viaExecutable"],240),
            "remote":label(&p["value"],160),"scope":label(&p["type"],24),
            "port":label(&r["port"],48),"direction":number(&r["direction"]),"protocol":number(&r["protocol"])}));
    }
    pub fn receive(&mut self, text: &str) -> bool {
        let mut changed = false;
        for op in operations(text, &["setBlocklists", "setRules", "updateRules"]) {
            if op["update"] == "setBlocklists" {
                self.lists.clear();
                for b in items(&op["blocklists"]) {
                    if self.lists.len() == POLICY_LIMIT {
                        self.truncated = true;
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
                    self.ready = true;
                }
                for key in items(&op["rulesRemoved"]).filter_map(id) {
                    self.rules.remove(&key);
                }
                for r in items(&op[if replace { "rules" } else { "rulesAdded" }]) {
                    if self.rules.len() == POLICY_LIMIT {
                        self.truncated = true;
                        break;
                    }
                    self.rule(r)
                }
            }
            changed = true;
        }
        self.ready && changed
    }
    pub fn snapshot(&self) -> Option<Value> {
        self.ready.then(|| {
            json!({"rules":self.rules.values().rev().collect::<Vec<_>>(),
            "lists":self.lists.values().collect::<Vec<_>>(),"truncated":self.truncated})
        })
    }
    pub fn action(&self, cmd: &Value) -> Option<Value> {
        let item = &cmd["item"];
        let key = id(&item["id"])?;
        // Require the exact confirmed row, including its previous state.
        if key <= 0 || !self.ready {
            return None;
        }
        let disabled = !item["disabled"].as_bool()?;
        match cmd["kind"].as_str()? {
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
