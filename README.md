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

Download the [x86-64 archive](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.2.0/spacedragon.littlesnitch-1.2.0-linux-x86_64.tar.gz) or the [AArch64 archive](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.2.0/spacedragon.littlesnitch-1.2.0-linux-aarch64.tar.gz) and [SHA256SUMS](https://github.com/SpaceshipCreative/omarchy-littlesnitch/releases/download/v1.2.0/SHA256SUMS). Each archive contains the full widget and one native executable. No compilation is needed.

For a fresh installation, run the following from the download directory. It checks the archive for the current CPU and stops if the plugin directory already exists. Archive installations require manual updates.

```sh
(
  set -eu
  id=spacedragon.littlesnitch
  archive="$id-1.2.0-linux-$(uname -m).tar.gz"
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

## Build and test from a Git checkout

Use stable Rust and Cargo. Run `./build.sh` to replace just the host's executable in `bin/<architecture>/`. Cargo uses the pinned dependencies in `backend/Cargo.lock` and keeps its build directory outside the plugin. The first build may download crates.

For a release on AArch64 Linux, build both bridges and package them with GNU tar, gzip, file and jq. The x86-64 target uses Rust's bundled linker.

```sh
./build.sh aarch64-unknown-linux-gnu
rustup target add x86_64-unknown-linux-musl
./build.sh x86_64-unknown-linux-musl
./package.sh
```

`dist/` contains the two archives and `SHA256SUMS`. See `THIRD-PARTY.txt` for dependency notices. The following checks run without contacting the daemon. The tooltip check uses Node.js and the bundle check uses Omarchy's manifest validator.

```sh
cargo test --manifest-path backend/Cargo.toml --locked
cargo clippy --manifest-path backend/Cargo.toml --locked --all-targets -- -D warnings
node tests/tooltip.cjs
./tests/bundles.sh
```
