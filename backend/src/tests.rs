use super::*;

fn live() -> Activity {
    let mut a = Activity::new();
    assert!(a.receive(
        r#"[{"update":"globalSettings","filterDisabled":false}]"#,
        1000
    ));
    a
}
fn snapshot(a: &mut Activity, stamp: u64) -> Value {
    serde_json::to_value(a.snapshot(stamp).unwrap()).unwrap()
}

#[test]
fn complete_seconds_revisions_and_expiration() {
    let mut a = live();
    a.receive(
        r#"[{"update":"setTrafficData","data":{"startTime":990,"timeQuantum":1,
        "bytesReceived":[500],"bytesSent":[22],"blockCount":[1]}}]"#,
        1000,
    );
    assert_eq!(snapshot(&mut a, 1000)["flash"], false);
    let revision = r#"[{"update":"updateTrafficData","data":{"updatedTime":999,"bytesReceived":53,"bytesSent":23,"blockCount":2}}]"#;
    a.receive(r#"[{"update":"updateTrafficData","data":{"updatedTime":999,"bytesReceived":40,"bytesSent":15,"blockCount":0}},
        {"update":"updateTrafficData","data":{"updatedTime":1000,"bytesReceived":101,"bytesSent":2,"blockCount":0}}]"#,1000);
    a.receive(revision, 1000);
    let view = snapshot(&mut a, 1000);
    assert_eq!(view["rx"], 53);
    assert_eq!(view["tx"], 23);
    assert_eq!(view["chart"][59], json!([53, 23, 2]));
    assert_eq!(view["blocked"], 3);
    assert_eq!(view["flash"], true);
    a.receive(revision, 1000);
    assert_eq!(snapshot(&mut a, 1000)["flash"], false);
    assert_eq!(snapshot(&mut a, 1001)["rx"], 101);
    assert_eq!(snapshot(&mut a, 1300)["blocked"], 0);
}

#[test]
fn invalid_data_is_never_a_valid_filter_or_sample() {
    let mut a = Activity::new();
    for bad in [
        "wat",
        r#"[{"update":"globalSettings","filterDisabled":"false"}]"#,
        "[]",
    ] {
        assert!(!a.receive(bad, 1000));
    }
    assert!(a.snapshot(1000).is_none());
    let mut a = live();
    for bad in [json!(-1), json!(true), json!(null), json!(MAX_INT + 1)] {
        let packet = json!([{"update":"updateTrafficData","data":{"updatedTime":999,
            "bytesReceived":bad,"bytesSent":42,"blockCount":1}}]);
        a.receive(&packet.to_string(), 1000);
    }
    a.receive(r#"[{"update":"updateTrafficData","data":{"updatedTime":77777,"bytesReceived":10,"bytesSent":42,"blockCount":1}}]"#,1000);
    assert_eq!(snapshot(&mut a, 1000)["chart"][59], json!([0, 0, 0]));
    assert_eq!(snapshot(&mut a, 77778)["rx"], 0);
}

#[test]
fn historical_buckets_and_live_events_do_not_overlap() {
    let mut a = live();
    a.receive(r#"[{"update":"setTrafficData","data":{"startTime":332,"timeQuantum":3,
        "bytesReceived":[100,101],"bytesSent":[10,11],"blockCount":[4,5]}},
        {"update":"trafficEvents","data":[{"type":"traffic","bytesReceived":512},{"type":"blocked"}]}]"#,1000);
    let frame = snapshot(&mut a, 1001);
    assert_eq!(frame["rx"], 512);
    assert_eq!(frame["chart"][59], json!([612, 10, 5]));
    assert_eq!(frame["flash"], true);
}

#[test]
fn filter_changes_require_explicit_state() {
    let cmd = json!({"kind":"filter","disabled":true});
    assert_eq!(Activity::new().action(&cmd), None);
    let a = live();
    for bad in [
        json!({}),
        json!({"action":"setFilterDisabled"}),
        json!({"kind":"filter","disabled":"true"}),
        json!({"kind":"filter","disabled":false}),
    ] {
        assert_eq!(a.action(&bad), None)
    }
    assert_eq!(
        a.action(&cmd),
        Some(json!({"action":"setFilterDisabled","filterDisabled":true}))
    );
}

fn details() -> Focus {
    let mut f = Focus::default();
    assert!(f.receive(&json!([
        {"update":"insertConnectionRows","rows":[
          {"id":1,"title":"A","indentationLevel":0,"statistics":{"bytesReceived":30}},
          {"id":2,"title":"B","indentationLevel":0,"statistics":{"bytesReceived":90,"lastBlocked":995}},
          {"id":3,"title":"C","indentationLevel":0,"statistics":{"bytesReceived":11,"lastBlocked":652}}]},
        {"update":"setTrafficData","data":{"startTime":700,"timeQuantum":1,"blockCount":vec![0;300]}}
    ]).to_string(),1000));
    f
}
#[test]
fn app_ranking_recent_denials_and_hosts() {
    let mut f = details();
    let v = f.snapshot().unwrap();
    assert_eq!(v["apps"][0]["name"], "B");
    assert_eq!(v["denied"].as_array().unwrap().len(), 1);
    assert_eq!(
        f.action(&json!({"kind":"app","id":2}), 1000),
        [json!({"action":"toggleDisclosure","id":2})]
    );
    f.receive(r#"[{"update":"insertConnectionRows","afterId":2,"rows":[
        {"id":4,"title":"host","indentationLevel":1,"statistics":{"bytesReceived":800,"lastBlocked":996}}
    ]},{"update":"updateConnectionRows","rows":[{"id":2,"isExpanded":true}],
        "statistics":[{"id":1,"statistics":{"bytesReceived":200}}]},
        {"update":"moveConnetionRows","startId":2,"endId":4,"targetId":null}]"#,1000);
    let v = f.snapshot().unwrap();
    assert_eq!(v["apps"][0]["name"], "A");
    assert_eq!(v["hosts"][0]["name"], "host");
    assert!(f.action(&json!({"kind":"app","id":4}), 1000).is_empty());
    assert_eq!(
        f.action(&json!({"kind":"app","id":null}), 1000),
        [json!({"action":"toggleDisclosure","id":2})]
    );
    f.receive(
        r#"[{"update":"removeConnectionRows","startId":2,"endId":4}]"#,
        1000,
    );
    assert!(f.snapshot().unwrap()["denied"]
        .as_array()
        .unwrap()
        .is_empty());
}

#[test]
fn chart_uses_temporary_selections_only() {
    let mut f = details();
    assert_eq!(
        f.select_time(1000),
        json!({"action":"setExplicitTimeFilter","startSecs":700,"endInclusiveSecs":999})
    );
    assert!(f.action(&json!({"kind":"focus","end":1}), 1000).is_empty());
    assert_eq!(
        f.action(&json!({"kind":"focus","end":950}), 1000),
        [json!({"action":"setExplicitTimeFilter","startSecs":946,"endInclusiveSecs":950})]
    );
    assert!(f.follow(1000).is_none());
    f.receive(r#"[{"update":"setTrafficData","data":{"startTime":946,"timeQuantum":1,"blockCount":[3,0,4,0,1]}}]"#,1000);
    assert_eq!(f.snapshot().unwrap()["blocked"], 8);
    f.action(&json!({"kind":"focus","end":0}), 1000);
    assert!(f.follow(1002).is_some());
}

#[test]
fn policies_require_the_original_confirmation() {
    let mut p = Policies::default();
    p.receive(
        r#"[{"update":"setRules","rules":[{"id":-1,"action":"allow","isDisabled":false},
        {"id":7,"action":"deny","isDisabled":false}]},
        {"update":"setBlocklists","blocklists":[{"id":-1,"name":"Local","disabled":false},
        {"id":5,"name":"Subscription","disabled":true}]}]"#,
    );
    let state = p.snapshot().unwrap();
    let rule = &state["rules"][0];
    assert_eq!(state["lists"].as_array().unwrap().len(), 1);
    assert_eq!(
        p.action(&json!({"kind":"rule","item":state["rules"][1]})),
        None
    );
    assert_eq!(
        p.action(&json!({"kind":"list","item":state["lists"][0]})),
        Some(json!({"action":"setBlocklistDisabled","blocklistId":5,"isDisabled":false}))
    );
    let cmd = json!({"kind":"rule","item":rule});
    assert_eq!(
        p.action(&cmd),
        Some(json!({"action":"setRuleDisabled","ruleId":7,"isDisabled":true}))
    );
    p.receive(r#"[{"update":"updateRules","rulesRemoved":[7],"rulesAdded":[{"id":7,"action":"allow","isDisabled":false}]}]"#);
    assert_eq!(p.action(&cmd), None);
    p.receive(r#"[{"update":"updateRules","rulesRemoved":[7]}]"#);
    assert_eq!(p.action(&cmd), None);
}

#[test]
fn labels_are_plain_text_bounded_and_free_of_controls() {
    let mut f = details();
    let marker = r#"<img src="https://example.invalid/tracker">"#;
    f.receive(
        &json!([{"update":"updateConnectionRows","rows":[
        {"id":2,"title":format!("{marker}\u{202e}\0\n")},{"id":1,"title":"A".repeat(1000)}]}])
        .to_string(),
        1000,
    );
    let s = f.snapshot().unwrap();
    assert_eq!(s["apps"][0]["name"], marker);
    assert_eq!(s["apps"][1]["name"].as_str().unwrap().len(), 96);
}

#[test]
fn multiplexed_frames_keep_stream_identity_and_one_line_per_response() {
    let mut out = vec![];
    write_frame(&mut out, 0, "online", live().snapshot(1000).unwrap()).unwrap();
    write_frame(&mut out, 33, "restricted", json!({})).unwrap();
    let text = String::from_utf8(out).unwrap();
    let rows: Vec<Value> = text
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0]["channel"], 0);
    assert_eq!(rows[0]["chart"].as_array().unwrap().len(), 60);
    assert_eq!(rows[1], json!({"channel":33,"status":"restricted"}));
}
