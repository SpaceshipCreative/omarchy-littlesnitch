// The bar holds just over five minutes of one-second samples. A bucket can be
// revised until that second is complete, so updates replace previous values.
use crate::{MAX_INT, WINDOW};
use serde::{Deserialize, Serialize};
use serde_json::{value::RawValue, Value};

const SLOTS: usize = WINDOW as usize + 10;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Operation<'a> {
    update: &'a str,
    filter_disabled: Option<bool>,
    #[serde(borrow)]
    data: Option<&'a RawValue>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Event<'a> {
    #[serde(rename = "type")]
    kind: &'a str,
    #[serde(default)]
    bytes_received: u64,
    #[serde(default)]
    bytes_sent: u64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct History {
    start_time: u64,
    time_quantum: u32,
    bytes_received: Vec<u64>,
    bytes_sent: Vec<u64>,
    block_count: Vec<u64>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Update {
    updated_time: u64,
    bytes_received: u64,
    bytes_sent: u64,
    block_count: u64,
}

#[derive(Clone, Copy, Default)]
struct Slot {
    stamp: u64,
    values: [u64; 3],
}

pub struct Activity {
    samples: [Slot; SLOTS],
    disabled: Option<bool>,
    coarse: bool,
    // The daemon re-sends its history every few seconds. With coarse buckets,
    // live events fill the chart from the first history at this bucket width,
    // so later copies may only seed buckets that had ended by then.
    quantum: u32,
    live_since: u64,
    flash: bool,
    ready: bool,
}

#[derive(Serialize)]
pub struct Snapshot {
    disabled: bool,
    end: u64,
    rx: u64,
    tx: u64,
    blocked: u64,
    flash: bool,
    ready: bool,
    #[serde(serialize_with = "serialize_chart")]
    chart: [[u64; 3]; 60],
}

fn serialize_chart<S: serde::Serializer>(
    chart: &[[u64; 3]; 60],
    serializer: S,
) -> Result<S::Ok, S::Error> {
    chart.as_slice().serialize(serializer)
}

impl Activity {
    pub fn new() -> Self {
        Self {
            samples: [Slot::default(); SLOTS],
            disabled: None,
            coarse: false,
            quantum: 0,
            live_since: 0,
            flash: false,
            ready: false,
        }
    }

    fn sample(&mut self, stamp: u64, values: [u64; 3], live: bool, now: u64) {
        if !(now.saturating_sub(WINDOW + 5)..=now + 3).contains(&stamp)
            || values.iter().any(|v| *v > MAX_INT)
        {
            return;
        }
        let slot = &mut self.samples[stamp as usize % SLOTS];
        let previous = if slot.stamp == stamp {
            slot.values[2]
        } else {
            0
        };
        if live && stamp + 3 >= now && values[2] > previous {
            self.flash = true;
        }
        *slot = Slot { stamp, values };
    }

    fn history(&mut self, h: History, now: u64) {
        let n = h.bytes_received.len();
        if !(1..=86400).contains(&h.time_quantum)
            || h.start_time > now + 3
            || n > 86400
            || n != h.bytes_sent.len()
            || n != h.block_count.len()
        {
            return;
        }
        self.ready = true;
        self.coarse = h.time_quantum > 1;
        if !self.coarse || h.time_quantum != self.quantum {
            self.samples.fill(Slot::default());
            self.live_since = now;
        }
        self.quantum = h.time_quantum;
        // Seed the chart from completed buckets at their native timestamps.
        // For coarser history, live events provide the one-second meter.
        let width = u64::from(h.time_quantum);
        if width > 5 {
            return;
        }
        for i in n.saturating_sub(SLOTS)..n {
            let stamp = (h.start_time + i as u64) * width;
            let values = [h.bytes_received[i], h.bytes_sent[i], h.block_count[i]];
            if self.coarse && stamp + width > self.live_since || values.iter().any(|v| *v > MAX_INT)
            {
                continue;
            }
            // Spread a bucket over its seconds. A whole bucket on its first
            // second puts one or two buckets in alternate chart columns.
            for second in 0..width {
                let share = values.map(|v| v / width + u64::from(second < v % width));
                self.sample(stamp + second, share, false, now);
            }
        }
    }

    pub fn receive(&mut self, text: &str, now: u64) -> bool {
        let Ok(ops) = serde_json::from_str::<Vec<Operation>>(text) else {
            return false;
        };
        if ops.len() > 2048 {
            return false;
        }
        let mut changed = false;
        for op in ops {
            if op.update == "globalSettings" && op.filter_disabled.is_some() {
                self.disabled = op.filter_disabled;
                changed = true;
            }
            let Some(raw) = op.data else { continue };
            match op.update {
                "setTrafficData" => {
                    if let Ok(h) = serde_json::from_str(raw.get()) {
                        self.history(h, now)
                    }
                }
                "updateTrafficData" if !self.coarse => {
                    if let Ok(u) = serde_json::from_str::<Update>(raw.get()) {
                        self.sample(
                            u.updated_time,
                            [u.bytes_received, u.bytes_sent, u.block_count],
                            true,
                            now,
                        );
                    }
                }
                "trafficEvents" if self.coarse => {
                    if let Ok(events) = serde_json::from_str::<Vec<Event>>(raw.get()) {
                        for e in events.iter().take(4096) {
                            let slot = self.samples[now as usize % SLOTS];
                            let old = if slot.stamp == now {
                                slot.values
                            } else {
                                [0; 3]
                            };
                            self.sample(
                                now,
                                [
                                    old[0].saturating_add(e.bytes_received),
                                    old[1].saturating_add(e.bytes_sent),
                                    old[2] + u64::from(e.kind == "blocked"),
                                ],
                                true,
                                now,
                            );
                        }
                    }
                }
                _ => {}
            }
        }
        changed
    }

    pub fn action(&self, request: &Value) -> Option<Value> {
        if request["kind"] != "filter" {
            return None;
        }
        let wanted = request["disabled"].as_bool()?;
        (self.disabled? != wanted)
            .then(|| serde_json::json!({"action":"setFilterDisabled","filterDisabled":wanted}))
    }

    pub fn snapshot(&mut self, now: u64) -> Option<Snapshot> {
        let end = now.saturating_sub(1);
        let mut out = Snapshot {
            disabled: self.disabled?,
            end,
            rx: 0,
            tx: 0,
            blocked: 0,
            ready: self.ready,
            flash: std::mem::take(&mut self.flash),
            chart: [[0; 3]; 60],
        };
        // Columns are fixed five-second spans of the clock, so a second stays in
        // one column and only the newest column grows between snapshots.
        let last = end / 5;
        for slot in &self.samples {
            if slot.stamp > end || last - slot.stamp / 5 >= 60 {
                continue;
            }
            let col = &mut out.chart[59 - (last - slot.stamp / 5) as usize];
            for (dest, n) in col.iter_mut().zip(slot.values) {
                *dest += n;
            }
            out.blocked += slot.values[2];
            if slot.stamp == end {
                out.rx = slot.values[0];
                out.tx = slot.values[1];
            }
        }
        Some(out)
    }
}
