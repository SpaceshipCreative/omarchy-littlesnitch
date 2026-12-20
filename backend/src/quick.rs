// Quick Block only creates explicit deny rules. These are the
// same fields as Little Snitch for Linux's Add Rule dialog.
use serde_json::{json, Value};
use std::net::IpAddr;

const NOTE: &str = "Omarchy Quick Block";

pub fn expiry(raw: &Value) -> Option<u64> {
    if raw == "Forever" {
        return Some(0);
    }
    let fields = raw.as_object()?;
    if fields.len() != 1 {
        return None;
    }
    fields
        .get("Until")
        .or_else(|| fields.get("until"))?
        .as_u64()
        .filter(|t| (1..=253402300799).contains(t))
}

pub fn path(s: &str) -> bool {
    s.starts_with('/') && s.len() <= 240 && s.trim() == s &&
        s.split('/').skip(1).all(|part| !matches!(part, "" | "." | "..")) &&
        !s.chars().any(|c| c.is_control() || matches!(c, '*' | '?' | '[' | ']' | '\u{ad}' | '\u{61c}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{feff}'))
}

pub fn address(s: &str) -> Option<String> {
    if let Some((base, mask)) = s.split_once('/') {
        let ip = base.parse::<IpAddr>().ok()?;
        let prefix = mask.parse::<u32>().ok()?;
        if prefix == 0 || prefix.to_string() != mask {
            return None;
        }
        let (bits, zeros) = match ip {
            IpAddr::V4(v) => (32u32, u32::from(v).trailing_zeros()),
            IpAddr::V6(v) => (128u32, u128::from(v).trailing_zeros()),
        };
        // Reject a host with a network prefix instead of silently widening it.
        if bits.checked_sub(prefix)? > zeros {
            return None;
        }
        return Some(if prefix == bits {
            ip.to_string()
        } else {
            format!("{ip}/{prefix}")
        });
    }
    s.parse::<IpAddr>().ok().map(|ip| ip.to_string())
}

pub fn dns(s: &str) -> Option<String> {
    let s = s.strip_suffix('.').unwrap_or(s);
    let valid = s.len() <= 253
        && s.contains('.')
        && s.rsplit('.')
            .next()?
            .bytes()
            .any(|c| c.is_ascii_alphabetic())
        && s.split('.').all(|part| {
            (1..=63).contains(&part.len())
                && !part.starts_with('-')
                && !part.ends_with('-')
                && part.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
        });
    valid.then(|| s.to_ascii_lowercase())
}

fn port_number(s: &str) -> Option<u16> {
    let n = s.parse::<u16>().ok()?;
    (n > 0 && n.to_string() == s).then_some(n)
}

pub fn port(s: &str) -> Option<String> {
    if matches!(s, "Any" | "0-65535" | "0 - 65535") {
        return Some("Any".into());
    }
    if let Some((a, b)) = s.split_once('-') {
        let low = port_number(a.trim_end_matches(' '))?;
        let high = port_number(b.trim_start_matches(' '))?;
        return (low < high).then(|| format!("{low}-{high}"));
    }
    port_number(s).map(|n| n.to_string())
}

pub fn validate(input: &Value) -> Result<Value, &'static str> {
    let protocol = match input.get("protocol") {
        None => 31,
        Some(v) => v
            .as_u64()
            .filter(|p| matches!(p, 1 | 2 | 4 | 8 | 16 | 31))
            .ok_or("invalidProtocol")?,
    };
    let port = match input.get("port") {
        None => "Any".to_string(),
        Some(v) => v
            .as_str()
            .filter(|s| *s == "Any" || !s.starts_with('0'))
            .and_then(port)
            .ok_or("invalidPort")?,
    };
    if port != "Any" && !matches!(protocol, 2 | 4 | 8) {
        return Err("portProtocol");
    }
    let duration = match input.get("duration") {
        None => 0,
        Some(v) => v
            .as_u64()
            .filter(|d| matches!(d, 0 | 900 | 3600 | 86400))
            .ok_or("invalidDuration")?,
    };
    let name = input["name"].as_str().ok_or("invalidApp")?;
    let via = input["via"].as_str().ok_or("invalidApp")?;
    if (!name.is_empty() && !path(name)) || (!via.is_empty() && (name.is_empty() || !path(via))) {
        return Err("invalidApp");
    }
    let direction = input["direction"]
        .as_u64()
        .filter(|d| (1..=3).contains(d))
        .ok_or("chooseDirection")?;
    let scope = input["scope"].as_str().ok_or("invalidRemote")?;
    let text = input["remote"].as_str().ok_or("invalidRemote")?;
    let remote = match scope {
        "domains" | "hosts" => dns(text).ok_or("invalidName")?,
        "ipAddresses" => address(text).ok_or("invalidIp")?,
        "any" if text.is_empty() && !name.is_empty() => String::new(),
        _ => return Err("invalidRemote"),
    };
    Ok(
        json!({"name":name,"via":via,"direction":direction,"scope":scope,
        "remote":remote,"action":"deny","duration":duration,"protocol":protocol,"port":port}),
    )
}

pub fn add(item: &Value, now: u64) -> Value {
    let lifetime = if item["duration"] == 0 {
        json!("Forever")
    } else {
        json!({"Until":item["until"]})
    };
    let executable = |key: &str| item[key].as_str().filter(|s| !s.is_empty());
    let mut remote = json!({"type":item["scope"]});
    if item["scope"] != "any" {
        remote["value"] = item["remote"].clone()
    }
    json!({"action":"addRule","rule":{
        "id":0,"primaryExecutable":executable("name"),"viaExecutable":executable("via"),
        "direction":item["direction"],"remotePattern":remote,"protocol":item["protocol"],"port":item["port"],
        "priority":1,"isDisabled":false,"action":"deny","lifetime":lifetime,
        "creationDate":now,"modificationDate":now,"notes":NOTE
    }})
}

pub fn matches(rule: &Value, item: &Value) -> bool {
    [
        "name",
        "via",
        "scope",
        "remote",
        "direction",
        "action",
        "port",
        "protocol",
    ]
    .iter()
    .all(|key| rule[key] == item[key])
}

// Only offer deletion for unmodified Quick Block rules with a complete,
// unambiguous preview. Built-in rules and unrelated user rules stay untouched.
pub fn owned(raw: &Value, row: &Value) -> bool {
    let complete = |field: &str, shown: &Value| {
        (raw[field].is_null() && shown == "")
            || raw[field]
                .as_str()
                .is_some_and(|s| !s.is_empty() && shown == s)
    };
    raw["notes"] == NOTE
        && raw["action"] == "deny"
        && raw["priority"] == 1
        && raw["protocol"] == row["protocol"]
        && raw["port"]
            .as_str()
            .and_then(port)
            .is_some_and(|p| row["port"] == p)
        && expiry(&raw["lifetime"]).is_some_and(|until| row["until"] == until)
        && raw["id"].as_i64().is_some_and(|i| i > 0)
        && complete("primaryExecutable", &row["name"])
        && complete("viaExecutable", &row["via"])
        && raw["remotePattern"]["type"] == row["scope"]
        && (raw["remotePattern"]["value"] == row["remote"]
            || (row["scope"] == "any" && raw["remotePattern"]["value"].is_null()))
        && validate(row).is_ok_and(|item| matches(row, &item))
}
