# Little Snitch for Omarchy

A native Omarchy bar widget for Little Snitch for Linux. Version 1.1 uses a single Rust backend shared by all displays. The included executable was built and tested on Qualcomm Snapdragon AArch64 with Little Snitch 1.1.1 and Quickshell 0.3.2. Python, PyGObject and libsoup are no longer required.

## Using the widget

- Left-click the shield to open the popup. Right-click it or click the large graph to open the [local Little Snitch interface](http://localhost:3031/).
- The chart covers five minutes. Upload is above the line and download is below it. The scale is square root to keep smaller transfers visible. Red marks indicate blocked attempts. Hover to see a five-second interval and the apps active then. Move off the chart to return to current rates and the five-minute ranking.
- Click an active or recently blocked app to see up to 12 destinations. Blocked destinations come first. The badge counts blocked attempts, including repeated attempts. The popup shows the top five apps and up to eight recently blocked apps.
- The header switch controls the network filter. Review and confirm the change. **Turning it off allows all connections until you turn it back on.** A warning replaces the shield while filtering is off.
- Rules and Blocklists let you switch existing user rules and subscriptions on or off. Built-in rules are read-only. The popup lists up to 256 entries per tab. Use the full interface for creating or editing entries and reviewing long or complex rules.
- Display selects the chart, a logarithmic rate meter or a shield, with optional numeric rates and a new-block indicator. A vertical bar shows the shield. Switch off live updates to disconnect whenever the popup is closed. This also stops status warnings while closed.
- Preferences are stored in the Omarchy config directory in `spacedragon.littlesnitch.ini`. The included language catalog is English with Omarchy's live locale formatting.

## Local data and compatibility

A single `snitch-bridge` process uses the Little Snitch web UI protocol at `ws://127.0.0.1:3031/stream` on the local machine. It connects directly and refuses redirects. The backend sleeps between socket events and scheduled updates. The bar refreshes once a second from a fixed-size history buffer. An open Activity, Rules or Blocklists tab uses an additional local connection in the same process. The five-minute app ranking refreshes every five seconds. The plugin does not send data to external servers, log or save traffic, store login credentials, or access private databases.

The widget follows the daemon's network scope. Its temporary chart selections leave the browser's saved time range alone. When history is coarser than five seconds, the chart fills from live events. If the local interface requires login, use the browser. The bridge is tied to the Linux web UI protocol and may need adjustment after a Little Snitch upgrade. There are no Mac profile, alert mode, temporary rule or timed filter pause controls.

## Installation and checks

Install the [Linux package for your architecture](https://obdev.at/products/littlesnitch-linux/download.html) and run its service. The plugin needs an executable `snitch-bridge` beside its QML files. To rebuild from source on the target machine, run `./build.sh` using stable Rust and Cargo. This uses the pinned dependencies in `backend/Cargo.lock` and places build artifacts outside the watched plugin directory. The first build may download crates.

To install from the source directory, run

```sh
plugin="$HOME/.config/omarchy/plugins/spacedragon.littlesnitch"
mkdir -p "$plugin"
cp -R ./*.qml ./Display.js ./qmldir ./manifest.json ./i18n ./README.md "$plugin/"
install -m 755 ./snitch-bridge "$plugin/snitch-bridge.new"
mv "$plugin/snitch-bridge.new" "$plugin/snitch-bridge"
omarchy plugin validate "$plugin"
omarchy agent look plugin "$plugin"
omarchy-shell shell rescanPlugins
omarchy bar put spacedragon.littlesnitch --section right --before omarchy.network
```

These source checks do not contact the daemon. The tooltip check uses Node.js only for testing.

```sh
cargo test --manifest-path backend/Cargo.toml --locked
cargo clippy --manifest-path backend/Cargo.toml --locked --all-targets -- -D warnings
node tests/tooltip.cjs
```

To remove the widget from the bar, run `omarchy plugin disable spacedragon.littlesnitch`. Disabling the widget leaves the Little Snitch service and its filtering settings alone.
