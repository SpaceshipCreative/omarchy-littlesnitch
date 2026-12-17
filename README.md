# Little Snitch for Omarchy

An independent Omarchy bar widget for Little Snitch for Linux. See live traffic, inspect blocked connections and manage filtering from the bar. All displays share one native Rust process.

## Install

Install [Little Snitch for Linux](https://obdev.at/products/littlesnitch-linux/download.html) and start its service first. The plugin uses Omarchy Shell and its Quickshell components. Little Snitch itself is distributed separately.

On **Intel or AMD (x86-64)** and **ARM64 (AArch64)**, review the repository and run this command for a new installation. Both native builds are included. The launcher picks one with `uname -m` and replaces itself with the Rust process.

```sh
omarchy plugin add https://github.com/SpaceshipCreative/omarchy-littlesnitch.git --enable
```

To update a Git installation, run `omarchy plugin update spacedragon.littlesnitch`. To remove the widget from the bar, run `omarchy plugin disable spacedragon.littlesnitch`. Disabling the widget leaves the Little Snitch service and its filtering settings alone.

### Download a single architecture

Download the [x86-64 archive](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.3.3/spacedragon.littlesnitch-1.3.3-linux-x86_64.tar.gz) or the [AArch64 archive](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.3.3/spacedragon.littlesnitch-1.3.3-linux-aarch64.tar.gz) and [SHA256SUMS](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.3.3/SHA256SUMS). Each archive contains the full widget and one native executable. No compilation is needed.

For a fresh installation, run the following from the download directory. It checks the archive for the current CPU and stops if the plugin directory already exists. Archive installations require manual updates.

```sh
(
  set -eu
  id=spacedragon.littlesnitch
  archive="$id-1.3.3-linux-$(uname -m).tar.gz"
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

1. Click the bar widget and select **Activity → Connections**. Choose an app. The list shows activity from the last five minutes, including connections that may have closed. Times show the last event Little Snitch reported.
2. Choose **Block this app** for every destination, or select a destination and choose **Block connection**. You can drill down from a domain to individual hosts and IPs when Little Snitch provides those details.
3. Review the app, destination and direction. Choose **Outgoing**, **Incoming** or **Both** if the selection combines directions. **Use name** and **Use IP** switch between the two when both are available. **Include subdomains** matches the domain and its subdomains. Switch it off for one exact host.
4. Choose **Review rule**, then **Block**. The widget waits for Little Snitch to report the new rule. A saved rule stays in effect until disabled or removed. Filtering must be on, and other rules can affect which rule wins.

You can also start from **Quick Block** in Activity or Rules. Enter an IPv4 or IPv6 address, a CIDR network such as `192.0.2.0/24`, or a full DNS name such as `example.org`. Use ASCII or Punycode for names. Pick **All apps** or specify an absolute executable path for **One app**. To match every destination, choose **Entire app** and supply the executable.

Quick Block creates regular-priority deny rules for all ports and protocols. It leaves personal and subscribed blocklists unchanged. The Rules tab can disable a rule or permanently remove a Quick Block rule after confirmation. Leave the `Omarchy Quick Block` note in place for the widget to recognize its rules. Open Little Snitch for other edits, port-specific rules, or the full list when the popup reaches its limit.

## Using the widget

- Left-click the shield to open the popup. Right-click it or click the large graph to open the [local Little Snitch interface](http://localhost:3031/).
- The chart covers five minutes. Upload is above the line and download is below it. The scale is square root to keep smaller transfers visible. Red marks indicate blocked attempts. Hover to see a five-second interval and the apps active then. Move off the chart to return to current rates and the five-minute ranking.
- Click an active or recently blocked app to see up to 32 destinations per level, ordered by last activity. The badge counts blocked attempts, including repeated attempts. The summary shows the top five apps and up to eight recently blocked apps. Connections shows up to 48 recently active apps.
- The header switch controls the network filter. Review and confirm the change. **Turning it off allows all connections until you turn it back on.** A warning replaces the shield while filtering is off.
- Rules and Blocklists let you switch existing user rules and subscriptions on or off. Built-in rules are read-only. The popup lists up to 256 entries per tab.
- Display selects the chart, a logarithmic rate meter or a shield, with optional numeric rates and a new-block indicator. A vertical bar shows the shield. Switch off live updates to disconnect whenever the popup is closed. This also stops status warnings while closed.
- Preferences are stored in the Omarchy config directory in `spacedragon.littlesnitch.ini`. The included language catalog is English with Omarchy's live locale formatting.

## Local data and compatibility

A single `snitch-bridge` process uses the Little Snitch web UI protocol at `ws://127.0.0.1:3031/stream` on the local machine. It connects directly and refuses redirects. The backend sleeps between socket events and scheduled updates. The bar refreshes once a second from a fixed-size history buffer. An open Activity, Rules or Blocklists tab uses an additional local connection in the same process. The five-minute app ranking refreshes every five seconds. The plugin does not send data to external servers, log or save traffic, store login credentials, or access private databases.

The widget follows the daemon's network scope. Its temporary chart selections leave the browser's saved time range alone. When history is coarser than five seconds, the chart fills from live events. If the local interface requires login, use the browser. The bridge is tied to the Linux web UI protocol and may need adjustment after a Little Snitch upgrade. There are no Mac profile, alert mode, temporary rule or timed filter pause controls.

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
./tests/feed.sh
./tests/bundles.sh
```

Run `./tests/popup.sh` in an unlocked Omarchy session to check opening, Connections, Quick Block keyboard focus, closing and reopening. It displays a temporary bar and panel for a few seconds using simulated data. Leave the panel undisturbed until the test finishes.
