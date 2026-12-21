# Little Snitch Widget for Omarchy

**Requires [Little Snitch for Linux](https://obdev.at/products/littlesnitch-linux/download.html) to be installed and running.** This independent Omarchy bar widget connects to the firewall on your computer. Little Snitch is a separate download and handles all traffic monitoring and rule enforcement.

See which apps are online, block connections by app or destination, and manage firewall rules without leaving the Omarchy bar. Optional alerts flag new destinations and matches against local threat lists.

<img src="preview.png" width="384" alt="The Activity panel shows a traffic graph, app usage and controls to view and block connections.">

*Preview with simulated traffic.*

## Install

Install [Little Snitch for Linux](https://obdev.at/products/littlesnitch-linux/download.html) first and check that its [local interface](http://localhost:3031/) opens. The widget runs in Omarchy Shell with Quickshell. Python 3 is needed only for threat list checks and AI reviews. Ollama and a local model are optional.

On **Intel or AMD (x86-64)** and **ARM64 (AArch64)**, review the repository and run this command for a new installation. Both native builds are included. The launcher picks one with `uname -m` and replaces itself with the Rust process.

```sh
omarchy plugin add https://github.com/SpaceshipCreative/omarchy-littlesnitch.git --enable
```

### Update or remove the widget

- Update a Git installation with `omarchy plugin update spacedragon.littlesnitch`.
- Hide the widget with `omarchy plugin disable spacedragon.littlesnitch`.
- Uninstall the widget with `omarchy plugin remove spacedragon.littlesnitch`.

Disabling or removing the widget leaves Little Snitch running and preserves its firewall rules, including rules you created through the widget.

### Licenses

The Omarchy widget, its Rust bridge and the optional Python helper use the [MIT License](LICENSE). The bridge’s dependencies retain their own licenses, listed in [third-party notices](THIRD-PARTY.txt).

Objective Development distributes [Little Snitch for Linux](https://help.obdev.at/littlesnitch-linux/introduction) separately. Its eBPF program and web interface use GPL version 2. Its daemon and command-line tool are proprietary freeware. The widget connects to the local service and includes no Little Snitch software.

### Download a single architecture

Choose the x86-64 or AArch64 archive and its matching `SHA256SUMS` from [published releases](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases). Each archive contains the full widget and one native executable. Connection warnings require version 1.4.0 or later. For a local build, use the files in `dist/` after running `./package.sh`.

For a fresh installation, run the following from the download directory. It checks the archive for the current CPU and stops if the plugin directory already exists. Archive installations require manual updates.

```sh
(
  set -eu
  id=spacedragon.littlesnitch
  archive="$id-1.5.1-linux-$(uname -m).tar.gz"
  grep -F "  $archive" SHA256SUMS | sha256sum --check -
  plugins="$HOME/.config/omarchy/plugins"
  mkdir -p "$plugins"
  mkdir "$plugins/$id"
  tar -xzf "$archive" -C "$plugins/$id" --strip-components=1
  omarchy plugin validate "$plugins/$id"
  omarchy-shell shell rescanPlugins
  omarchy plugin enable "$id" --section right
)
```

The AArch64 widget was tested on a Qualcomm Snapdragon with Little Snitch 1.1.1 and Quickshell 0.3.2. The x86-64 bridge uses static musl and was tested against the live service under QEMU. The full desktop UI still needs testing on an x86-64 Omarchy machine.

## Quick Block

1. Click the bar widget and select **Activity → View & block connections**. Choose an app. The list shows activity from the last five minutes, including connections that may have closed. Times show the last event Little Snitch reported.
2. Choose **Block this app** for every destination, or use **Review & block** beside a destination and choose **Block connection**. You can drill down from a domain to individual hosts and IPs when Little Snitch provides those details.
3. Review the app, destination and direction. Choose **Outgoing**, **Incoming** or **Both** if the selection combines directions. **Use name** and **Use IP** switch between the two when both are available. **Include subdomains** matches the domain and its subdomains. Switch it off for one exact host.
4. Choose **Forever**, **15 min**, **1 hour** or **1 day**. Select **Review rule**, check the local expiry time, then choose **Block**. The deadline starts at review. Return to the editor and review again if it has passed. The widget waits for Little Snitch to report the new rule with the same deadline. Filtering must be on, and other rules can affect which rule wins.

**Back to Activity** stays at the top as you scroll. Use **Back** to go up one level or **All apps** to return to the list from an app.

You can also start from **Quick Block** in Activity or Rules. Enter an IPv4 or IPv6 address, a CIDR network such as `192.0.2.0/24`, or a full DNS name such as `example.org`. Use ASCII or Punycode for names. Pick **All apps** or specify an absolute executable path for **One app**. To match every destination, choose **Entire app** and supply the executable.

Quick Block creates regular-priority deny rules. The default covers all ports and protocols. Choose TCP, UDP or SCTP to enter a port from 1 to 65535 or an ascending range such as `8000-8099`. Leave it blank for all ports. ICMP and Other have no port input. **Use observed** copies a specific protocol and port from the selected connection when available. It leaves personal and subscribed blocklists unchanged. The Rules tab can disable a rule or permanently remove a Quick Block rule after confirmation. Leave the `Omarchy Quick Block` note in place for the widget to recognize its rules. Open Little Snitch for other edits or the full list when the popup reaches its limit.

## Connection warnings

Warnings are off by default. Threat list checks and Ollama reviews require Python 3 at `/usr/bin/python3` with its standard library. They never create rules or probe destinations.

1. Under **Settings**, enable **Check destinations locally**. Choose **Download or refresh lists** to fetch the [HaGeZi Threat Intelligence Feeds](https://github.com/hagezi/dns-blocklists#threat-intelligence-feeds) Mini domain list and IPv4 list from jsDelivr over HTTPS. The CDN sees the download request and your public IP. The widget sends no lookup queries to the CDN. Refresh manually before the local copy expires after 48 hours.
2. Open an app in Activity. A warning triangle marks visible destination names or IPs that match the lists. Open a row for the actual peer details from Little Snitch. The widget checks the hostname and its parent domains, the IPv4 address and whether the selection contains both allowed and blocked traffic. A shared IP or a parent domain can match unrelated sites. An unlisted destination can still be unsafe. Missing, expired and unsupported data are labeled separately.
3. For optional AI assistance, start [Ollama in local-only mode](https://docs.ollama.com/faq#how-do-i-disable-ollamas-cloud-features) with `OLLAMA_NO_CLOUD=1` on the server and install a small tool-capable GGUF model such as [qwen3:1.7b](https://ollama.com/library/qwen3:1.7b). Enable **Add a local Ollama review**, enter the installed model name and choose **Test model**. This checks model metadata. The widget never downloads a model.
4. Open a destination. The widget displays the evidence first. The AI assessment is optional and can be wrong. Review the app, direction and exact destination before deciding whether to block. If Ollama is unavailable or returns an invalid response, the local checks and manual controls still work.

The short-lived `profile_connection.py` helper receives input over a pipe. The helper caches the two public lists in `$XDG_CACHE_HOME/spacedragon.littlesnitch/hagezi.txt` (normally under `~/.cache`). A failed refresh preserves the previous copy. The helper uses Ollama’s [tool-calling API](https://docs.ollama.com/capabilities/tool-calling) directly on `127.0.0.1:11434`. It accepts one argument-free `check_destination` call for the current selection. The model sees list outcomes, Punycode and public IP flags, direction and recent allow/block flags. App names, paths, domains, IPs and traffic contents stay out of the prompt. The tool has no general network, command or firewall interface. Changing the selection discards pending results.

### Background alerts

With live updates and local checks enabled, turn on **Background alerts** in Settings. One extra read-only view follows the last five minutes across displays. Every five seconds the widget samples up to 128 recent visible domain or IP labels, gradually expanding entries under the first 48 apps. This is best-effort coverage. Collapsed, missing or abbreviated names and busy periods can hide peers. Matching runs locally without Ollama. Refresh expired lists manually.

Activity shows recent warnings for up to 15 minutes, with list matches and bursts first. The widget suppresses repeats of the same warning for one app and peer for 15 minutes, subject to a 1,024-key memory cap. Disabling background checks clears the list warnings in Activity. The shared watcher stops when both monitoring options are off.

### Desktop notifications

To silence the widget, turn off **Desktop notifications** at the top of **Settings**. The switch stays off across restarts. Monitoring, Activity warnings, optional security history and firewall rules keep working. Turn it back on to restore your previous frequency and alert types.

The default is **one notification every 4 hours** at most. You can also choose **15 min**, **1 hour** or **24 hours**. The limit applies across all displays and categories while the widget runs. Notifications describe the reason and omit app and destination names.

With monitoring enabled, choose which warnings can appear on the desktop. Threat list matches and bursts of eight new destinations in a minute are on by default for their respective monitors. Individual new destinations stay in Activity unless you opt in. The controls appear for the monitors you have enabled.

Choose **Mute 8h** beside a warning in Activity or in Settings for a temporary break. Choose **Resume** to end it early. The mute survives a restart. Quiet warnings are never queued for later delivery.

### Per-app activity

Turn on **Watch for new app destinations** in Settings to learn up to 2,048 executable-chain and peer pairs in memory. This works independently of reputation lists and Ollama. It needs live updates. The first 30 seconds seed the baseline silently. An intact domain or IP seen for a verified executable after that can trigger an alert. Eight new labels in a minute for one app trigger a burst warning. Browsers and updates can legitimately do this. The observer shares the background view’s sampling limits. Missing identity data skips the comparison. Reconnection, disabling the option or **Reset learned destinations** starts learning over. Older pairs may be evicted and reported again.

### Why a connection is allowed or denied

Select an app or destination to see the current policy. The inspector shows the last enabled covering rule, a matching blocklist entry or the daemon default. More specific rules may apply to individual connections within a group. Drill down for a narrower selection. Current policy can differ from the rule in effect at the time of an earlier event. [Little Snitch documents rule precedence](https://help.obdev.at/littlesnitch-linux/rules).

## Security history

In **Settings → Security history**, choose **Off** (the default), **Session**, **1 day** or **7 days**. Open **Security history** from Activity or **View history** from Settings. The newest 100 warnings and confirmed changes made through the widget are shown. This includes background alerts, flagged selections, rule changes, blocklist toggles and filter changes. Other clients’ changes and cancelled or unconfirmed requests are excluded.

**Session** keeps events in memory until the widget unloads. **1 day** and **7 days** save only event types and timestamps in the widget’s local preferences. Expired entries are pruned at startup and once a minute while running. **Show names this session** adds app and destination names to new entries in memory. Turning it off discards those names. Switching to Session clears the saved copy. Choose **Clear → Clear all?** to erase entries, or select **Off** to erase entries and stop recording.

## Using the widget

- Left-click the shield to open the popup. Right-click it or click the large graph to open the [local Little Snitch interface](http://localhost:3031/).
- The chart covers five minutes. Upload is above the line and download is below it. The scale is square root to keep smaller transfers visible. Red marks indicate blocked attempts. Hover to see a five-second interval and the apps active then. Move off the chart to return to current rates and the five-minute ranking.
- Click an active or recently blocked app to see up to 32 destinations per level, ordered by last activity. The badge counts blocked attempts, including repeated attempts. The summary shows the top five apps and up to eight recently blocked apps. Connections shows up to 48 recently active apps.
- The header switch controls the network filter. Review and confirm the change. **Turning it off allows all connections until you turn it back on.** A warning replaces the shield while filtering is off.
- Rules and Blocklists let you switch existing user rules and subscriptions on or off. Built-in rules are read-only. The popup lists up to 256 entries per tab.
- Settings selects the chart, a logarithmic rate meter or a shield, with optional numeric rates and a new-block indicator. A vertical bar shows the shield. Switch off live updates to disconnect whenever the popup is closed. This also stops status warnings while closed.
- Preferences are stored in the Omarchy config directory in `spacedragon.littlesnitch.ini`. The included language catalog is English with Omarchy's live locale formatting.

## Local data and compatibility

A single `snitch-bridge` process uses the Little Snitch web UI protocol at `ws://127.0.0.1:3031/stream` on the local machine. It connects directly and refuses redirects. The backend sleeps between socket events and scheduled updates. The bar refreshes once a second from a fixed-size history buffer. An open Activity, Rules or Blocklists tab uses an additional local connection in the same process. The five-minute app ranking refreshes every five seconds. The widget keeps traffic samples in memory. Optional security history saves only event types and timestamps. The widget neither stores login credentials nor accesses private databases. Its only external requests are the optional manual list downloads described above.

The widget follows the daemon's network scope. Its temporary chart selections leave the browser's saved time range alone. When history is coarser than five seconds, the chart fills from live events. If the local interface requires login, use the browser. The bridge is tied to the Linux web UI protocol and may need adjustment after a Little Snitch upgrade. Timed Quick Blocks request the daemon’s native Until lifetime, so the widget does not need to stay running to delete a rule. The Linux 1.1.1 UI displays deadlines but its editor only creates permanent rules. Verify timed rule support on your daemon. If the change is unconfirmed, check Rules in Little Snitch before retrying. The widget never retries a timed request as permanent. The Rules tab shows deadlines and lets you remove a Quick Block early. There is no timed global filter pause.

## Build and test from a Git checkout

Use stable Rust and Cargo. Run `./build.sh` to replace just the host's executable in `bin/<architecture>/`. Cargo uses the pinned dependencies in `backend/Cargo.lock` and keeps its build directory outside the plugin. The first build may download crates.

For a release on AArch64 Linux, build both bridges and package them with GNU tar, gzip, file and jq. The x86-64 target uses Rust's bundled linker.

```sh
./build.sh aarch64-unknown-linux-gnu
rustup target add x86_64-unknown-linux-musl
./build.sh x86_64-unknown-linux-musl
./package.sh
```

`build.sh` stamps each executable with a hash of the backend source, and `bin/<architecture>/snitch-bridge --version` prints the version and stamp. `package.sh` stops if either executable was built from different source, or if `backend/Cargo.toml` and `manifest.json` have different versions.

`dist/` contains the two archives and `SHA256SUMS`. See `THIRD-PARTY.txt` for dependency notices. The following checks run without contacting the daemon. The tooltip check uses Node.js, the feed check runs Omarchy Shell without a display, and the bundle check uses Omarchy's manifest validator.

```sh
cargo test --manifest-path backend/Cargo.toml --locked
cargo clippy --manifest-path backend/Cargo.toml --locked --all-targets -- -D warnings
node tests/tooltip.cjs
python3 -B tests/test_profile.py
./tests/connections.sh
./tests/feed.sh
./tests/background.sh
./tests/history.sh
./tests/bundles.sh
```

Run `./tests/popup.sh` in an unlocked Omarchy session to check opening, Connections, Quick Block keyboard focus, closing and reopening. It displays a temporary bar and panel for a few seconds using simulated data. Leave the panel undisturbed until the test finishes.

With Little Snitch running, use `python3 tests/live_watch.py` and `python3 tests/live_watch.py --behavior` for optional read-only sampling checks. Both print counts without connection labels.
