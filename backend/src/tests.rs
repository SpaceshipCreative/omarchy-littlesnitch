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
    // The bucket from 996 is spread over 996-998. The one from 999 overlaps live events.
    assert_eq!(frame["chart"][58], json!([100, 10, 4]));
    assert_eq!(frame["chart"][59], json!([512, 0, 1]));
    assert_eq!(frame["flash"], true);
}

#[test]
fn chart_columns_are_fixed_spans_of_the_clock() {
    let mut a = live();
    // Steady 300 bytes in each three-second bucket, from 690 to 998.
    let packet = json!([{"update":"setTrafficData","data":{"startTime":230,"timeQuantum":3,
        "bytesReceived":vec![300; 103],"bytesSent":vec![0; 103],"blockCount":vec![0; 103]}}]);
    a.receive(&packet.to_string(), 1000);
    let rx = |a: &mut Activity, now: u64| -> Vec<u64> {
        snapshot(a, now)["chart"]
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c[0].as_u64().unwrap())
            .collect()
    };
    let first = rx(&mut a, 1001);
    // Every whole column holds five seconds of the steady rate.
    assert!(first[..58].iter().all(|&v| v == 500), "{first:?}");
    assert_eq!(first[58], 400);
    // Until the next five-second boundary, the older columns don't move.
    for now in 1002..=1005 {
        assert_eq!(rx(&mut a, now)[..59], first[..59]);
    }
    // Then the chart scrolls by exactly one column.
    assert_eq!(rx(&mut a, 1006)[..58], first[1..59]);
}

#[test]
fn resent_coarse_history_does_not_count_live_seconds_twice() {
    let mut a = live();
    // Three-second buckets from 993. Bucket indexes, not seconds, as the daemon sends them.
    let history = |rx: &[u64]| {
        let zero = vec![0; rx.len()];
        json!([{"update":"setTrafficData","data":{"startTime":331,"timeQuantum":3,
            "bytesReceived":rx,"bytesSent":zero,"blockCount":zero}}])
        .to_string()
    };
    let event = r#"[{"update":"trafficEvents","data":[{"type":"traffic","rowId":1,"bytesReceived":100,"bytesSent":0}]}]"#;
    let total = |a: &mut Activity| -> u64 {
        let chart = snapshot(a, 1003)["chart"].clone();
        chart
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c[0].as_u64().unwrap())
            .sum()
    };
    // Connect at 997, inside the bucket that started at 996.
    a.receive(&history(&[300, 50]), 997);
    for now in 997..1003 {
        a.receive(event, now);
    }
    assert_eq!(total(&mut a), 900);
    // The daemon re-sends its history every few seconds, now with the
    // buckets completed while live events were already being counted.
    a.receive(&history(&[300, 250, 300, 300]), 1003);
    assert_eq!(total(&mut a), 900);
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
        [
            json!({"action":"selectRow","id":2}),
            json!({"action":"toggleDisclosure","id":2})
        ]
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
    for bad in [
        json!({"kind":"focus","end":950}),
        json!({"kind":"focus","start":1,"end":1}),
        json!({"kind":"focus","start":951,"end":950}),
        json!({"kind":"focus","start":945,"end":950}),
        json!({"kind":"focus","start":1000,"end":1001}),
    ] {
        assert!(f.action(&bad, 1000).is_empty(), "{bad}");
    }
    assert_eq!(
        f.action(&json!({"kind":"focus","start":946,"end":950}), 1000),
        [json!({"action":"setExplicitTimeFilter","startSecs":946,"endInclusiveSecs":950})]
    );
    assert!(f.follow(1000).is_none());
    f.receive(r#"[{"update":"setTrafficData","data":{"startTime":946,"timeQuantum":1,"blockCount":[3,0,4,0,1]}}]"#,1000);
    assert_eq!(f.snapshot().unwrap()["blocked"], 8);
    // The newest column is still filling and can be shorter.
    f.action(&json!({"kind":"focus","start":995,"end":996}), 1000);
    f.receive(r#"[{"update":"setTrafficData","data":{"startTime":946,"timeQuantum":1,"blockCount":[3,0,4,0,1]}}]"#,1000);
    assert_eq!(f.snapshot().unwrap()["start"], 946);
    f.receive(r#"[{"update":"setTrafficData","data":{"startTime":995,"timeQuantum":1,"blockCount":[2,0]}}]"#,1000);
    let s = f.snapshot().unwrap();
    assert_eq!(
        (s["start"].clone(), s["end"].clone(), s["blocked"].clone()),
        (json!(995), json!(996), json!(2))
    );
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

fn rules() -> Policies {
    let mut p = Policies::default();
    assert!(p.receive(r#"[{"update":"setRules","rules":[]}]"#));
    p
}

fn draft() -> Value {
    json!({"name":"/usr/bin/firefox","via":"","scope":"domains","remote":"Example.ORG.","direction":1})
}

fn preview(p: &mut Policies, item: &Value) -> Value {
    assert_eq!(p.action(&json!({"kind":"preview","item":item})), None);
    p.snapshot().unwrap()["review"].clone()
}

#[test]
fn quick_block_requires_an_exact_single_use_review() {
    let mut p = rules();
    let create = |item: &Value| json!({"kind":"create","item":item});
    assert!(p.action(&create(&draft())).is_none());
    let reviewed = preview(&mut p, &draft());
    let item = &reviewed["item"];
    assert_eq!(item["remote"], "example.org");
    let mut other = item.clone();
    other["direction"] = json!(3);
    assert!(p.action(&create(&other)).is_none());
    preview(&mut p, &draft());
    let rule = p.action(&create(item)).unwrap();
    assert_eq!(rule["action"], "addRule");
    let r = &rule["rule"];
    assert_eq!(r["primaryExecutable"], "/usr/bin/firefox");
    assert_eq!(
        r["remotePattern"],
        json!({"type":"domains","value":"example.org"})
    );
    assert_eq!(r["direction"], 1);
    assert_eq!(r["action"], "deny");
    assert_eq!(r["id"], 0);
    assert!(p.action(&create(item)).is_none());
}

#[test]
fn quick_block_handles_ipv4_ipv6_hosts_ranges_and_entire_apps() {
    for (scope, text, expected, app, direction) in [
        ("ipAddresses", "192.0.2.14", "192.0.2.14", "", 2),
        ("ipAddresses", "2001:db8:0::4", "2001:db8::4", "", 3),
        (
            "ipAddresses",
            "203.0.113.0/24",
            "203.0.113.0/24",
            "/usr/bin/mail",
            1,
        ),
        ("ipAddresses", "2001:db8::/64", "2001:db8::/64", "", 2),
        (
            "hosts",
            "Mail.Example.org",
            "mail.example.org",
            "/usr/bin/mail",
            3,
        ),
        ("any", "", "", "/usr/bin/mail", 3),
    ] {
        let v = json!({"scope":scope,"remote":text,"direction":direction,"name":app,"via":""});
        let item = quick::validate(&v).unwrap();
        let mut r = quick::add(&item, 1000)["rule"].clone();
        assert_eq!(r["direction"], direction);
        assert_eq!(r["remotePattern"]["type"], scope);
        if scope == "any" {
            assert!(r["remotePattern"].get("value").is_none())
        } else {
            assert_eq!(r["remotePattern"]["value"], expected)
        }
        assert_eq!(r["primaryExecutable"].is_null(), app.is_empty());
        r["id"] = json!(14);
        let mut p = rules();
        p.receive(&json!([{"update":"updateRules","rulesAdded":[r]}]).to_string());
        let row = p.snapshot().unwrap()["rules"][0].clone();
        assert_eq!(row["quick"], true);
        assert_eq!(preview(&mut p, &v)["error"], "duplicate");
        assert_eq!(
            p.action(&json!({"kind":"remove","item":row})),
            Some(json!({"action":"deleteRules","ruleIds":[14]}))
        );
    }
}

#[test]
fn quick_block_rejects_ambiguous_or_broad_input() {
    for (scope, remote) in [
        ("any", ""),
        ("domains", "com"),
        ("hosts", "*.example.org"),
        ("domains", "https://example.org"),
        ("hosts", "a.\u{202e}b"),
        ("hosts", "x.org,foo.org"),
        ("domains", "127.0.0.1"),
        ("ipAddresses", "1.2.3.4:8"),
        ("ipAddresses", "192.0.2.8/24"),
        ("ipAddresses", "192.0.2.0/33"),
        ("ipAddresses", "::/0"),
        ("ipAddresses", "::1/129"),
        ("localNet", ""),
        ("unknown", "anything"),
    ] {
        assert!(quick::validate(
            &json!({"scope":scope,"remote":remote,"name":"","via":"","direction":3})
        )
        .is_err());
    }
    for path in [
        "firefox",
        "/../bin",
        "/usr/*",
        "/bin/\nmail",
        "/bin/\u{202e}mail",
        "/",
    ] {
        let mut v = draft();
        v["name"] = json!(path);
        assert!(quick::validate(&v).is_err())
    }
    for d in [json!(0), json!(4), json!("1"), json!(null)] {
        let mut v = draft();
        v["direction"] = d;
        assert!(quick::validate(&v).is_err());
    }
}

#[test]
fn a_complete_list_from_the_daemon_clears_truncation() {
    let set = |n: i64| {
        let rules: Vec<_> = (1..=n)
            .map(|i| json!({"id":i,"action":"deny","isDisabled":false}))
            .collect();
        json!([{"update":"setRules","rules":rules}]).to_string()
    };
    let mut p = Policies::default();
    p.receive(&set(300));
    let state = p.snapshot().unwrap();
    assert_eq!(state["truncated"], true);
    assert_eq!(state["rules"].as_array().unwrap().len(), 256);
    assert_eq!(preview(&mut p, &draft())["error"], "tooManyRules");
    // Removals can't complete the list: the rules left out are unknown.
    p.receive(r#"[{"update":"updateRules","rulesRemoved":[1,2,3]}]"#);
    assert_eq!(preview(&mut p, &draft())["error"], "tooManyRules");
    p.receive(&set(10));
    assert_eq!(p.snapshot().unwrap()["truncated"], false);
    assert!(preview(&mut p, &draft())["item"].is_object());
    // Blocklists are counted on their own and leave Quick Block alone.
    let lists: Vec<_> = (1..=300)
        .map(|i| json!({"id":i,"name":format!("List {i}"),"disabled":false}))
        .collect();
    p.receive(&json!([{"update":"setBlocklists","blocklists":lists}]).to_string());
    let state = p.snapshot().unwrap();
    assert_eq!(state["truncated"], false);
    assert_eq!(state["listsTruncated"], true);
    assert!(preview(&mut p, &draft())["item"].is_object());
}

#[test]
fn concurrent_edits_and_unrelated_rules_are_protected() {
    let mut p = rules();
    let item = preview(&mut p, &draft())["item"].clone();
    let mut r = quick::add(&item, 1000)["rule"].clone();
    r["id"] = json!(3);
    let update = |r: &Value| {
        json!([{"update":"updateRules","rulesRemoved":[3],"rulesAdded":[r]}]).to_string()
    };
    p.receive(&update(&r));
    assert!(p.action(&json!({"kind":"create","item":item})).is_none());
    let earlier = p.snapshot().unwrap()["rules"][0].clone();
    r["notes"] = json!("Unrelated rule");
    p.receive(&update(&r));
    let current = p.snapshot().unwrap()["rules"][0].clone();
    for rule in [earlier, current] {
        assert!(p.action(&json!({"kind":"remove","item":rule})).is_none());
    }
}

#[test]
fn connection_picker_uses_selected_inspector_and_rejects_stale_rows() {
    let mut f = details();
    f.action(&json!({"kind":"app","id":1}), 1000);
    f.receive(r#"[{"update":"insertConnectionRows","afterId":1,"rows":[
        {"id":9,"title":"short","indentationLevel":1,"isLeaf":true,"statistics":{"lastAllowed":999}}]}]"#,1000);
    assert!(f.action(&json!({"kind":"drill","id":2}), 1000).is_empty());
    assert_eq!(
        f.action(&json!({"kind":"drill","id":9}), 1000),
        [json!({"action":"selectRow","id":9})]
    );
    f.receive(
        r#"[{"update":"setInspector","row":1,"primaryExecutable":"/wrong"}]"#,
        1000,
    );
    assert!(f.snapshot().unwrap()["inspector"].is_null());
    f.receive(r#"[{"update":"setInspector","row":9,"primaryExecutable":"/usr/bin/test","viaExecutable":"/usr/bin/parent","ipAddress":"192.0.2.7","remoteName":{"type":"host","value":"Example.org"},"isInbound":true}]"#,1000);
    let s = &f.snapshot().unwrap()["inspector"];
    assert_eq!(s["ip"], "192.0.2.7");
    assert_eq!(s["direction"], 2);
    assert_eq!(s["dns"], "example.org");
    assert_eq!(s["via"], "/usr/bin/parent");
    f.receive(
        r#"[{"update":"removeConnectionRows","startId":9,"endId":9}]"#,
        1000,
    );
    assert!(f.snapshot().unwrap()["inspector"].is_null());
}

#[test]
fn warnings_use_complete_destinations_and_current_interval_only() {
    let mut f = details();
    f.action(&json!({"kind":"app","id":1}), 1000);
    let long = format!("{}.{}.example.org", "a".repeat(60), "b".repeat(60));
    f.receive(&json!([{"update":"insertConnectionRows","afterId":1,"rows":[
        {"id":4,"title":"Mail.Example.org.","indentationLevel":1,"statistics":{"lastBlocked":999,"lastAllowed":698}},
        {"id":5,"title":"192.0.2.7","indentationLevel":1},
        {"id":6,"title":"bad\u{202e}.org","indentationLevel":1},
        {"id":7,"title":long,"indentationLevel":1}
    ]}]).to_string(), 1000);
    let s = f.snapshot().unwrap();
    let rows = s["hosts"].as_array().unwrap();
    let hint = |id: u64| &rows.iter().find(|r| r["id"] == id).unwrap()["indicator"];
    assert_eq!(hint(4), "mail.example.org");
    assert_eq!(hint(5), "192.0.2.7");
    assert!(hint(6).is_null() && hint(7).is_null());
    f.action(&json!({"kind":"drill","id":4}), 1000);
    assert!(f.snapshot().unwrap()["inspector"].is_null());
    f.receive(
        r#"[{"update":"setInspector","row":4,"ipAddress":"192.0.2.0/24",
        "remoteName":{"type":"host","value":"Mail.Example.org."}}]"#,
        1000,
    );
    let s = &f.snapshot().unwrap()["inspector"];
    assert!(s["ip"].is_null());
    assert_eq!(s["blocked"], true);
    assert_eq!(s["allowed"], false);
    f.receive(
        r#"[{"update":"updateConnectionRows","statistics":[
        {"id":4,"statistics":{"lastAllowed":999,"lastBlocked":998}}]}]"#,
        1000,
    );
    let s = &f.snapshot().unwrap()["inspector"];
    assert_eq!(s["allowed"], true);
    assert_eq!(s["blocked"], true);
    f.receive(
        r#"[{"update":"updateConnectionRows","rows":[{"id":4,"title":"new.example.org"}]}]"#,
        1000,
    );
    assert!(f.snapshot().unwrap()["inspector"].is_null());
    let select = r#"[{"update":"setInspector","row":4,"ipAddress":"192.0.2.8"}]"#;
    f.receive(select, 1000);
    assert_eq!(f.snapshot().unwrap()["inspector"]["ip"], "192.0.2.8");
    f.receive(r#"[{"update":"insertConnectionRows","afterId":1,"rows":[{"id":4,"title":"other.net","indentationLevel":1}]}]"#,1000);
    assert!(f.snapshot().unwrap()["inspector"].is_null());
    f.receive(select, 1000);
    f.receive(r#"[{"update":"removeConnectionRows","startId":4,"endId":4},
        {"update":"insertConnectionRows","afterId":1,"rows":[{"id":4,"title":"other.net","indentationLevel":1}]}]"#,1000);
    assert!(f.snapshot().unwrap()["inspector"].is_null());
}

#[test]
fn watch_expands_recent_rows_and_only_reports_intact_peers() {
    let mut watch = Watch::default();
    assert!(watch.receive(&json!([
        {"update":"setTrafficData","data":{"startTime":700,"timeQuantum":1,"blockCount":vec![0;300]}},
        {"update":"insertConnectionRows","rows":[
          {"id":1,"indentationLevel":0,"title":"App","statistics":{"lastAllowed":999}},
          {"id":2,"indentationLevel":1,"title":"Foo.example","isLeaf":true,"statistics":{"lastAllowed":999}},
          {"id":3,"indentationLevel":1,"title":"bad\n.example","isLeaf":true,"statistics":{"lastAllowed":999}},
          {"id":4,"indentationLevel":1,"title":"192.0.2.7","isMoreItems":true,"statistics":{"lastAllowed":999}},
          {"id":5,"indentationLevel":1,"title":"old.example","statistics":{"lastBlocked":100}},
          {"id":6,"indentationLevel":0,"title":"Other","isExpanded":true,"statistics":{"lastAllowed":998}},
          {"id":7,"indentationLevel":1,"title":"192.0.2.7","isLeaf":true,"statistics":{"lastBlocked":998}}]}
    ]).to_string(),1000));
    assert_eq!(
        watch.expand(1000),
        vec![json!({"action":"toggleDisclosure","id":1})]
    );
    assert!(watch.expand(1005).is_empty());
    let data = watch.snapshot(1000).unwrap();
    assert_eq!(data["peers"].as_array().unwrap().len(), 2);
    assert_eq!(data["peers"][0]["name"], "foo.example");
    assert_eq!(data["peers"][1]["app"], "Other");
    assert!(watch.snapshot(1020).is_none());
    let mut view = View::Watch(Box::new(watch));
    assert!(view
        .actions(&json!({"kind":"filter","disabled":true}), 1000)
        .is_empty());
}

#[test]
fn behavior_requires_a_verified_identity_and_learns_per_app() {
    let mut watch = Watch::behavioral();
    watch.receive(r#"[{"update":"insertConnectionRows","rows":[{"id":1,"title":"Browser","indentationLevel":0},{"id":2,"title":"Browser","indentationLevel":0}]}]"#,1000);
    let peer = |key, host: &str, at| {
        json!({"id":key,"indentationLevel":1,"title":host,
        "isLeaf":true,"statistics":{"lastAllowed":at}})
    };
    let update = |items: Vec<Value>, now: u64| {
        json!([
        {"update":"insertConnectionRows","afterId":1,"rows":items},
        {"update":"setTrafficData","data":{"startTime":now-300,"timeQuantum":1,"blockCount":vec![0;300]}}
    ]).to_string()
    };
    watch.receive(&update(vec![peer(10, "old.example", 990)], 1000), 1000);
    assert!(watch.snapshot(1000).unwrap()["events"]
        .as_array()
        .unwrap()
        .is_empty());
    assert!(watch
        .expand(1001)
        .contains(&json!({"action":"selectRow","id":1})));
    watch.receive(
        r#"[{"update":"setInspector","row":1,"primaryExecutable":"/usr/bin/mail"}]"#,
        1002,
    );
    assert_eq!(watch.snapshot(1005).unwrap()["learning"], true);
    let rows = (0..8)
        .map(|n| peer(20 + n, &format!("site{n}.example"), 1038))
        .collect();
    watch.receive(&update(rows, 1040), 1040);
    let s = watch.snapshot(1040).unwrap();
    let events = s["events"].as_array().unwrap();
    assert_eq!(events.len(), 8);
    assert_eq!(events.iter().filter(|e| e["kind"] == "burst").count(), 1);
    assert!(!s.to_string().contains("/usr/bin"));
    assert_eq!(watch.snapshot(1042).unwrap()["events"], json!([]));
    watch.receive(&update(vec![peer(44, "later.example", 1110)], 1111), 1111);
    assert_eq!(
        watch.snapshot(1111).unwrap()["events"][0]["kind"],
        "firstSeen"
    );
    watch.receive(&json!([{"update":"insertConnectionRows","afterId":2,"rows":[peer(45,"later.example",1110)]}]).to_string(),1111);
    assert_eq!(watch.snapshot(1111).unwrap()["events"], json!([]));
    watch.expand(1111);
    watch.receive(
        r#"[{"update":"setInspector","row":2,"primaryExecutable":"/usr/bin/chat"}]"#,
        1112,
    );
    assert_eq!(
        watch.snapshot(1112).unwrap()["events"][0]["kind"],
        "firstSeen"
    );
}

#[test]
fn behavioral_baseline_is_bounded_and_starts_empty() {
    let mut w = Watch::behavioral();
    w.receive(r#"[{"update":"insertConnectionRows","rows":[{"id":1,"title":"App","indentationLevel":0}]}]"#, 1000);
    w.expand(1000);
    w.receive(
        r#"[{"update":"setInspector","row":1,"primaryExecutable":"/app"}]"#,
        1000,
    );
    for batch in 0..17 {
        let rows: Vec<_> = (0..128)
            .map(|k| {
                json!({"id":k+2,"title":format!("test-{batch}-{k}.example"),
            "indentationLevel":1,"statistics":{"lastAllowed":999}})
            })
            .collect();
        w.receive(&json!([{"update":"insertConnectionRows","afterId":1,"rows":rows},
         {"update":"setTrafficData","data":{"startTime":700,"timeQuantum":1,"blockCount":vec![0;300]}}]).to_string(),1000);
        let s = w.snapshot(1000).unwrap();
        assert_eq!(s["learned"], ((batch + 1) * 128).min(2048));
        assert_eq!(s["events"], json!([]));
    }
    assert!(Watch::behavioral().snapshot(1000).is_none());
}

#[test]
fn current_policy_uses_the_last_enabled_covering_match_only() {
    let mut f = details();
    f.action(&json!({"kind":"app","id":1}), 1000);
    let mut inspect = |cover: Value| {
        let frame = json!([{"update":"setInspector","row":1,"defaultAction":"allow",
            "coveringRules":cover,"relatedRules":[{"type":"rule","id":2,"action":"deny"}]}]);
        f.receive(&frame.to_string(), 1000);
        f.snapshot().unwrap()["inspector"]["decision"].clone()
    };
    let allow = json!({"type":"rule","id":8,"action":"allow","isDisabled":false,
        "remotePattern":{"type":"domains","value":"example.org"},"protocol":2,"port":"443","direction":1});
    let disabled = json!({"type":"rule","id":5,"action":"deny","isDisabled":true});
    let listed = json!({"type":"blocklist","isDisabled":false,"value":"test.example",
        "blocklists":[[1,"List\u{202e} A"],[2,"List B"]]});
    assert_eq!(
        inspect(json!([disabled])),
        json!({"kind":"default","action":"allow","related":true})
    );
    let s = inspect(json!([listed, allow, disabled]));
    assert_eq!(s["rule"]["id"], 8);
    assert_eq!(s["rule"]["remote"], "example.org");
    assert_eq!(s["rule"]["port"], "443");
    let blocked = inspect(json!([allow, listed, disabled]));
    assert_eq!(blocked["action"], "deny");
    assert_eq!(blocked["names"], json!(["List A", "List B"]));
    assert!(inspect(json!([listed,{"type":"future","isDisabled":false}])).is_null());
    assert!(inspect(json!([{"type":"rule","action":"deny"}])).is_null());
    assert!(inspect(Value::Null).is_null());
    assert!(inspect(json!(vec![disabled; 4097])).is_null());
}

#[test]
fn timed_denies_pin_the_deadline_and_never_fall_back_to_forever() {
    for seconds in [900u64, 3600, 86400] {
        let mut p = rules();
        let mut d = draft();
        d["duration"] = json!(seconds);
        d["until"] = json!(1);
        let prepare = |p: &mut Policies| {
            p.action_at(&json!({"kind":"preview","item":d}), 1000);
            p.snapshot().unwrap()["review"]["item"].clone()
        };
        let create = |v: &Value| json!({"kind":"create","item":v});
        let mut tampered = prepare(&mut p);
        assert_eq!(tampered["until"], 1000 + seconds);
        tampered["until"] = json!(0);
        assert!(p.action_at(&create(&tampered), 1001).is_none());
        let too_late = prepare(&mut p);
        assert!(p.action_at(&create(&too_late), 1000 + seconds).is_none());
        let rollback = prepare(&mut p);
        assert!(p.action_at(&create(&rollback), 999).is_none());
        let valid = prepare(&mut p);
        let mut rule = p.action_at(&create(&valid), 1005).unwrap()["rule"].clone();
        assert_eq!(rule["lifetime"], json!({"Until":1000+seconds}));
        rule["id"] = json!(99);
        p.receive(&json!([{"update":"setRules","rules":[rule]}]).to_string());
        let row = p.snapshot().unwrap()["rules"][0].clone();
        assert_eq!(row["until"], 1000 + seconds);
        assert_eq!(row["quick"], true);
        p.action_at(&json!({"kind":"preview","item":d}), 1010);
        assert_eq!(p.snapshot().unwrap()["review"]["error"], "duplicate");
        assert!(p
            .action_at(&json!({"kind":"remove","item":row}), 1015)
            .is_some());
        rule["lifetime"] = json!({"Until":0});
        p.receive(&json!([{"update":"setRules","rules":[rule]}]).to_string());
        assert_eq!(p.snapshot().unwrap()["rules"][0]["quick"], false);
        assert!(p
            .action_at(&json!({"kind":"remove","item":row}), 1015)
            .is_none());
    }
    assert_eq!(quick::expiry(&json!({"until":12345})), Some(12345));
    assert_eq!(quick::expiry(&json!({"Until":123,"until":456})), None);
    for invalid in [json!(-1), json!("900"), json!(1), json!(null), json!(true)] {
        let mut d = draft();
        d["duration"] = invalid;
        assert_eq!(quick::validate(&d), Err("invalidDuration"));
    }
}

#[test]
fn protocol_and_port_survive_review_creation_readback_and_removal() {
    for (mask, port, canonical) in [
        (31, "Any", "Any"),
        (1, "Any", "Any"),
        (2, "443", "443"),
        (4, "53", "53"),
        (8, "1 - 65535", "1-65535"),
        (16, "Any", "Any"),
    ] {
        let mut p = rules();
        let mut d = draft();
        d["protocol"] = json!(mask);
        d["port"] = json!(port);
        let v = preview(&mut p, &d)["item"].clone();
        assert_eq!(v["port"], canonical);
        let mut other = v.clone();
        other["protocol"] = json!(0);
        assert!(p.action(&json!({"kind":"create","item":other})).is_none());
        let v = preview(&mut p, &d)["item"].clone();
        let mut raw = p.action(&json!({"kind":"create","item":v})).unwrap()["rule"].clone();
        assert_eq!(raw["protocol"], mask);
        assert_eq!(raw["port"], canonical);
        raw["id"] = json!(76);
        raw["port"] = json!(if port == "Any" { "0 - 65535" } else { port });
        p.receive(&json!([{"update":"setRules","rules":[raw]}]).to_string());
        let row = p.snapshot().unwrap()["rules"][0].clone();
        assert_eq!(row["quick"], true);
        assert_eq!(preview(&mut p, &d)["error"], "duplicate");
        d["port"] = json!("1234");
        d["protocol"] = json!(4);
        assert!(preview(&mut p, &d)["item"].is_object());
        raw["port"] = json!("1234");
        p.receive(&json!([{"update":"setRules","rules":[raw]}]).to_string());
        assert!(p.action(&json!({"kind":"remove","item":row})).is_none());
    }
    for (mask, port) in [
        (2, "0"),
        (2, "0-65535"),
        (2, "65536"),
        (4, "10-1"),
        (4, "1-1"),
        (4, "x"),
        (2, "+3"),
        (2, "03"),
        (1, "9"),
        (16, "80"),
        (31, "80"),
        (6, "Any"),
        (0, "Any"),
        (32, "Any"),
        (2, "80,443"),
    ] {
        let mut d = draft();
        d["protocol"] = json!(mask);
        d["port"] = json!(port);
        assert!(quick::validate(&d).is_err(), "{mask} {port}");
    }
    let mut f = details();
    f.action(&json!({"kind":"app","id":1}), 1000);
    f.receive(
        r#"[{"update":"setInspector","row":1,"protocol":6,"port":443}]"#,
        1000,
    );
    let selected = &f.snapshot().unwrap()["inspector"];
    assert_eq!(selected["observedProtocol"], 2);
    assert_eq!(selected["observedPort"], 443);
}
