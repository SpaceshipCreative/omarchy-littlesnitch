# Little Snitch protection plan

Implement in order on the 1.4.0 widget. Each feature has its own local commit, regression tests, and documentation. Keep the installed checkout and real firewall settings unchanged. Run policy writes against fixtures, use read-only checks for service compatibility, and verify both packaged architectures after bridge changes.

## 1. Background destination alerts

Add one opt-in watcher in the shared widget store. Use a separate, bounded connection view to observe recent app destinations without changing the open popup. Batch checks against the existing local reputation cache. Deduplicate by app and destination, limit desktop notifications, and keep private identifiers off the lock screen. Stop with the preference, live feed, or last bar. Show coverage and cache problems.

Verify live data shape without logging traffic. Test disabled and offline states, repeated and changing rows, missed or stale cache data, notification limits, and safe notification text.

## 2. First-seen destinations and unusual behavior

Use validated app identities to build a bounded, in-memory baseline. Distinguish the initial sample from new destinations and flag a burst of new peers. Make this an independent preference with a reset. Explain the observations without automatically blocking.

Test independent apps, repeats, time windows, initial learning, reconnects, and eviction. Check that opt-out clears learned state.

## 3. Explain firewall decisions

Use the selected inspector’s default action and ordered covering rules to show the last enabled match, including blocklist hits. Identify related exceptions and the filter-off state. Describe current policy separately from historical traffic.

Test precedence, disabled rules, defaults, blocklists, partial selections, malformed responses, and selection changes.

## 4. Temporary blocks and timed restrictions

Offer fixed duration choices for app and destination deny rules. Include duration and end time in review and show active deadlines in Rules. Prefer native expiry. Never silently substitute permanent rules or pause the global filter. Preserve explicit confirmation for early removal.

Test accepted lifetimes, expired or changed previews, duplicate rules, creation acknowledgements, and expiry behavior with a simulated clock. Document any limits of daemon support.

## 5. Ports and protocols

Add protocol and port controls to Quick Block. Validate canonical numeric ports and ranges, reject incompatible combinations, and include scope in review, creation, duplicate checks, ownership, and acknowledgement.

Test valid and invalid ranges, masks, confirmation tampering, scope mismatches and the existing unrestricted defaults.

## 6. Privacy-controlled security history

Add a bounded, opt-in review log for alerts and confirmed policy changes. Offer retention choices, redaction and immediate clearing. Keep history local, with a session-only option and no saved traffic by default.

Test retention, limits, redaction, clearing, disabling and safe rendering. Re-run the complete suite and package checks, then record remaining verification limits.
