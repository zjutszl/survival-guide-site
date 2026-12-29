# Doomsday Survival Guide — Operator Quickstart

English | [简体中文](QUICKSTART.zh-CN.md) | [README](../README.md)

Zero-authorization deployment guide for online mirrors, offline Wi-Fi hotspots, local sharing nodes, physical media, and integrity verification.

> **Privacy isolation:** Bookmarks (`ark:bookmarks`), Flash Card schedules (`ark:schedules`), and round-size preferences (`ark:prefs`) stay strictly inside each visitor's browser local storage. They are never added to snapshots, portable ZIPs, clone packs, or sync payloads.

> **Pre-built Release ZIPs vs Building From Source:** Pre-built release ZIPs (see [README](../README.md)) require **neither** Node.js nor Go—unzip and double-click `1-OPEN-GUIDE.html` or `2-START-NODE.*` (or run `sudo bash 2B-PI-HOTSPOT-INSTALL.sh` on Raspberry Pi). Only building from a `git clone` requires **Section 0**.

---

## 0. Build From Source (After `git clone`)

Built artifacts (`bin/`, `dist/`, `keys/`, and `release-kits/`) are git-ignored, so a fresh `git clone` does not include `./bin/arknode`, `./dist`, or `./node-data`.

- **Prerequisites:** **Node.js `>= 22`** and **Go `>= 1.22`**. There are zero third-party npm packages or external Go modules.

### Option A: Build Your Own Signed Node & Snapshot

```sh
# 1. Generate offline Root + Release Ed25519 keys (keep keys/local/root.key.pem private)
node builder/trust.mjs keygen --out keys/local

# 2. Build native ./bin/arknode (auto-embeds keys/local/root.pub.b64) and signed ./dist
make build-node build-site KEYS_DIR=keys/local

# 3. Optional: install arknode onto PATH (also visible under sudo secure_path)
sudo install -m 0755 ./bin/arknode /usr/local/bin/arknode
```

This produces:

- Executable node binary: `./bin/arknode` (plus `/usr/local/bin/arknode` if you ran step 3)
- Signed static snapshot directory: `./dist` (servable read-only via `--data ./dist`, or cloned into a managed directory with `./bin/arknode clone --from ./dist --data ./node-data`)

### Option B: Build Only `arknode` to Clone an Existing Mirror

```sh
# Embed the mirror's base64 root public key (or pass --trust-key at runtime)
make build-node ROOT_PUB_B64=<mirror-root-pubkey-b64>
./bin/arknode clone --from https://<mirror-host> --data ./node-data --locales zh-Hans,en
```

### Build Portable & Seed Kits (`make kit`)

Build deterministic offline ZIP kits (6 lightweight single-platform ZIPs, 5 Seed Kits bundling all 6 signed platform binaries, and `SHA256SUMS.txt`) into `release-kits/`:

```sh
# Auto-generates keys/local if KEYS_DIR is omitted and keys/local does not exist yet
make kit

# Optional overrides with an existing keys dir: primary kit language, integer version, and subset of locales
make kit KEYS_DIR=keys/local KIT_LANG=zh-Hans VERSION=2 LOCALES=zh-Hans,en
```

- `KIT_LANG` (default `en`): sets the primary language of `1-OPEN-GUIDE.html` and the leading language section of `3-README.txt`.
- `VERSION` (default `1`): monotonic integer snapshot version written to `manifest.json`.
- `LOCALES` (default: all 11): comma-separated locale codes to include.

---

## 1. Zero-Argument Local Node & `/_node` Console (`arknode` / `arknode start`)

Running `./bin/arknode` (or `./bin/arknode start`) with no arguments starts a personal sharing node suitable for laptops and desktops:

```sh
./bin/arknode
```

What it does automatically:

- **Snapshot discovery:** Searches `data/`, `node-data/`, and `dist/` (relative to the binary parent directory and current working directory), then the current directory, for `state.json` or `manifest.json`.
- **Port selection:** Binds the first free port in `8080..8099` on `0.0.0.0` (falling back to an OS-assigned port if all 20 are busy).
- **Local console (`/_node`):** Opens `http://127.0.0.1:<port>/_node` in your browser with Captive Portal off. The dashboard accepts only loopback connections (`127.0.0.1` / `::1`), requires `POST` plus a 256-bit CSRF token for `/_node/sync` and `/_node/stop`, and displays a large inline SVG QR code, LAN share URL, USB/URL update form, and **Stop** button.
- **Read-only vs managed mode:**
  - **Managed (`state.json`):** Created by `arknode clone` (or pre-built portable ZIPs). Enables LAN peer discovery and in-place USB/URL updates through `/_node/sync`.
  - **Read-only (`manifest.json`):** Direct static snapshots such as `./dist`. Serves normally, but disables LAN discovery and in-place `/_node/sync` updates.

| Flag | Default | Purpose |
| --- | --- | --- |
| `--data <dir>` | auto-discover | Node data directory (`state.json`) or flat snapshot directory (`manifest.json`) |
| `--addr <host:port>` | first free `8080..8099` | Explicit HTTP listen address |
| `--trust-key <b64>` | compiled-in pin | Explicit base64 Ed25519 root public key override (never auto-read from disk) |
| `--no-browser` | `false` | Do not auto-open `http://127.0.0.1:<port>/_node` |
| `--no-lan-discovery` | `false` | Disable UDP LAN discovery broadcasting and peer sync |

---

## 2. Static Hosting / GitHub Pages / Cloudflare Pages / IPFS

The built `dist/` folder is a pure static site with relative links, zero external requests, and zero required backend logic.

- **GitHub Pages / Cloudflare Pages / any HTTP server:** Upload the contents of `dist/` as-is. Keep `keys.json`, `keys.sig`, `manifest.json`, and `manifest.sig` at the site root so `arknode` clients can verify and clone from your mirror.
- **IPFS:** Add `dist/` recursively and share the resulting CID:

```sh
ipfs add -r dist/
```

- **Static hosting vs live `arknode`:**
  - Static hosts provide full zero-JS reading, Smart Folders, language switching, client-side search (with JS via `search.json`), Flash Cards (`cards.json`), `/{lang}/offline.html`, root trust metadata (`keys.*`, `manifest.*`), and `binaries/*` (if built with binaries).
  - A live `arknode` process is required for zero-JS server-side `/search`, content packs (`/clone/pack.zip` and `/clone/pack.tar.gz`), and dynamic offline `/clone/kit/<target>.zip` ZIP streaming (cross-platform streaming requires a Seed Kit snapshot containing all 6 signed platform binaries). On pure static hosts, those `/clone/*` links on `*/clone.html` return 404.

---

## 3. Linux / Raspberry Pi Offline Open Hotspot (`SURVIVAL-GUIDE`)

Linux and Raspberry Pi nodes can broadcast an open Wi-Fi access point (`SURVIVAL-GUIDE`) with Captive Portal redirection so nearby phones, tablets, and laptops open the guide immediately.

### One-Click Permanent Hotspot (Recommended — Raspberry Pi OS)

From a built git checkout (after **Section 0**):

```sh
sudo bash deploy/install-pi-hotspot.sh
```

Or from an extracted Linux portable or Seed Kit ZIP:

```sh
sudo bash 2B-PI-HOTSPOT-INSTALL.sh
```

Preview generated `NetworkManager` and `systemd` configs without root or Linux:

```sh
bash deploy/install-pi-hotspot.sh --dry-run --out-dir ./pi-preview
```

Key options for `deploy/install-pi-hotspot.sh`:

| Flag | Default | Purpose |
| --- | --- | --- |
| `--iface <name>` | auto-detect `/sys/class/net/*/wireless` | Wireless interface name |
| `--ip <ipv4>` | `10.77.0.1` | Static IPv4 address on a `/24` subnet |
| `--ssid <name>` | `SURVIVAL-GUIDE` | Open Wi-Fi SSID (1–32 printable ASCII chars) |
| `--channel <1-13>` | `6` | 2.4 GHz Wi-Fi channel (`1..13`) |
| `--data <dir>` | auto-detect | Source managed (`state.json`) or flat (`manifest.json`) snapshot directory |
| `--arknode <path>` | auto-detect | Path to `arknode` binary |
| `--trust-key <b64>` | compiled-in pin | Explicit base64 Ed25519 root public key written into the unit when provided |
| `--install-dir <dir>` | `/opt/survival-guide` | Target installation directory |
| `--dry-run` | `false` | Render configs without modifying `/etc` or `/opt` |
| `--out-dir <dir>` | temp dir | Destination for `--dry-run` rendered configs |

What the installer does:

- Verifies snapshot signatures **before** modifying `/etc` or `/opt/survival-guide`, and never auto-reads `root.pub.b64` from disk.
- Installs missing `hostapd`, `dnsmasq`, and `iproute2` packages via `apt-get` when online (failing cleanly before system changes if offline and packages are missing).
- Copies `arknode`, data, scripts, and available quickstarts (`QUICKSTART.md`, `QUICKSTART.zh-CN.md`) into `/opt/survival-guide`.
- Writes `/etc/NetworkManager/conf.d/99-survival-guide-unmanaged.conf` and `/etc/systemd/system/survival-hotspot.service` (`Restart=always`, `RestartSec=5`, `--lan-discovery`), unblocks Wi-Fi, disables conflicting default `hostapd` / `dnsmasq` services, starts the hotspot, and prints QR codes plus the rollback command.

Uninstall and restore normal Wi-Fi management in one command (preserves `/opt/survival-guide/data` by default; pass `--purge` to delete `/opt/survival-guide` too, or `--dry-run` to preview):

```sh
sudo bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh
sudo bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh --purge
bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh --dry-run
```

### Manual / Foreground Hotspot (`deploy/linux-hotspot.sh`)

#### Prerequisites (Debian / Ubuntu / Raspberry Pi OS)

Install packages and disable auto-started system daemons so ports 53/67 stay free:

```sh
sudo apt-get install -y hostapd dnsmasq iproute2
sudo systemctl disable --now hostapd dnsmasq
sudo rfkill unblock wifi
sudo nmcli device set wlan0 managed no
```

#### Preview Without Root (`--dry-run`)

```sh
bash deploy/linux-hotspot.sh --dry-run --out-dir ./hotspot-preview
```

Inspect `./hotspot-preview/hostapd.conf` and `./hotspot-preview/dnsmasq.conf` before launching live.

#### Launch Live Hotspot

Ensure **Section 0** is complete so `./bin/arknode` and `./dist` (or `./node-data`) exist:

```sh
sudo bash deploy/linux-hotspot.sh \
  --ip 10.77.0.1 \
  --ssid SURVIVAL-GUIDE \
  --channel 6 \
  --data ./dist \
  --arknode ./bin/arknode
```

- Pass `--iface <name>` to override auto-detection from `/sys/class/net/*/wireless`.
- Pass `--data ./node-data --lan-discovery` when serving a managed clone to enable LAN peer sync.
- If `./bin/arknode` was built without `KEYS_DIR` / `ROOT_PUB_B64`, pass `--trust-key "$(cat keys/local/root.pub.b64)"` explicitly.
- Redirects OS Captive Portal probes (`/generate_204`, `/hotspot-detect.html`, `/connecttest.txt`, `/ncsi.txt`) to `http://10.77.0.1/`.
- Prints terminal QR codes for both Wi-Fi SSID and URL.
- Press `Ctrl+C` to stop `arknode`, `dnsmasq`, and `hostapd` and remove the temporary IP cleanly.

---

## 4. Windows / macOS / Android Termux (Local & LAN Node)

On Windows, macOS, and Android Termux, `arknode` intentionally does **not** alter system firewalls or DNS. Enable your OS built-in hotspot (or join an existing LAN) and share the HTTP URL.

### Clone, Serve & Print QR Codes

Linux / macOS / Android Termux (use `./bin/arknode` from Section 0, or `arknode-linux-arm64` on Termux without root):

```sh
./bin/arknode clone --from https://<mirror-host> --data ./node-data --locales zh-Hans,en
./bin/arknode serve --data ./node-data --addr 0.0.0.0:8080 --lan-discovery
./bin/arknode qr --url http://<your-lan-ip>:8080/
```

Windows PowerShell:

```powershell
.\arknode-windows-amd64.exe clone --from https://<mirror-host> --data .\node-data --locales zh-Hans,en
.\arknode-windows-amd64.exe serve --data .\node-data --addr 0.0.0.0:8080 --lan-discovery
.\arknode-windows-amd64.exe qr --url http://<your-lan-ip>:8080/
```

- Omit `--locales` to mirror all 11 locales. Add `--with-binaries` during `clone` (or `sync`) when building or updating a Seed Kit node that keeps all 6 signed platform binaries.
- Use port `8080` so no root or administrator privileges are required.

### `arknode serve` & `arknode qr` Flags

| Command & Flag | Default | Purpose |
| --- | --- | --- |
| `serve --addr <host:port>` | `:8080` | HTTP listen address (use `0.0.0.0:8080` for LAN sharing) |
| `serve --lan-discovery` | `false` | Broadcast/listen on UDP `255.255.255.255:47719` to sync peers in the same trust domain (requires `state.json`) |
| `serve --sync-url <url-or-dir>` | empty | Upstream HTTP/IPFS URL or local directory for periodic sync (requires `state.json`) |
| `serve --sync-interval <dur>` | `5m` | Interval between periodic `--sync-url` checks |
| `serve --captive-portal` | `true` | Redirect OS Captive Portal probes to `/` |
| `serve --local-console` | `false` | Opt in to the loopback-only `/_node` console in `serve` mode |
| `qr --url <url>` | required | HTTP URL encoded in the terminal QR code |
| `qr --ssid <name>` | empty | Render a second QR code for an open Wi-Fi SSID |
| `qr --plain` | `false` | Output monochrome ASCII without ANSI colors |

---

## 5. USB / SD Card / Bluetooth & Radio-Silence Offline Clone

### Single-File Offline HTML (No Server Needed)

Each locale includes a self-contained single HTML file at `/{lang}/offline.html` (for example `en/offline.html` or `zh-Hans/offline.html`). Transfer it over USB, SD card, or system Bluetooth file transfer and open it directly in any browser (`file://`).

### Offline Directory Clone & Incremental Sync

Copy a signed snapshot directory (or extracted `survival-guide-static.tar.gz`) onto a USB drive or SD card. On the target machine, run offline with radios disabled:

```sh
# First-time clone from USB / SD card
./bin/arknode clone --from /media/usb/survival-guide --data ./node-data --locales zh-Hans,en

# Incremental sync when a newer snapshot arrives (inherits locales from state.json)
./bin/arknode sync --from /media/usb/survival-guide-v2 --data ./node-data

# Expand an existing clone to all 11 locales
./bin/arknode sync --from /media/usb/survival-guide-v2 --data ./node-data --locales all
```

Every file is verified against the Ed25519 signature chain and SHA-256 hashes in a staging directory before atomic activation. Incomplete copies, tampered files, or version downgrades abort automatically and leave the previous snapshot intact and servable.

---

## 6. Offline SHA-256 Verification, First-Run Unblock & Custom Trust Root

Verify an entire snapshot directory (including optional binaries):

```sh
./bin/arknode verify --dir ./snapshot
./bin/arknode verify --dir ./snapshot --locales zh-Hans,en --require-binaries
```

### Platform Checksums & First-Run Unblock

Linux:

```sh
sha256sum arknode-linux-amd64
chmod +x ./arknode-linux-amd64
```

macOS (Gatekeeper):

```sh
shasum -a 256 arknode-darwin-arm64
xattr -dr com.apple.quarantine <unzipped-folder>
chmod +x ./arknode-darwin-arm64
```

If macOS still blocks the first launch, open **System Settings -> Privacy & Security** and click **Allow Anyway** (or **Open Anyway**).

Windows (SmartScreen):

```powershell
Get-FileHash .\arknode-windows-amd64.exe -Algorithm SHA256
Unblock-File .\arknode-windows-amd64.exe
```

If Windows SmartScreen warns on first launch, click **More info -> Run anyway**.

### Custom Community Trust Root

By default, `arknode` trusts only its compiled-in Ed25519 root public key and never auto-loads an unsigned `root.pub.b64` from disk. Independent communities pass `--trust-key` explicitly:

```sh
./bin/arknode verify --dir ./snapshot --trust-key <base64-root-pubkey>
./bin/arknode sync --from /media/usb/snapshot --data ./node-data --trust-key <base64-root-pubkey>
./bin/arknode serve --data ./node-data --addr 0.0.0.0:8080 --trust-key <base64-root-pubkey>
```

---

## 7. Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `./bin/arknode: No such file or directory` after `git clone` | Build artifacts are git-ignored | Run **Section 0** (`node builder/trust.mjs keygen --out keys/local` then `make build-node build-site KEYS_DIR=keys/local`), or download a pre-built release ZIP. |
| macOS still blocks `bin/arknode` after right-clicking `2-START-NODE.command` | Gatekeeper quarantine stays on `bin/arknode` separately | Run `xattr -dr com.apple.quarantine <unzipped-folder>`, or click **Allow Anyway** / **Open Anyway** under **System Settings -> Privacy & Security**. |
| Windows SmartScreen blocks `2-START-NODE.bat` or `arknode-windows-amd64.exe` | Unsigned executable downloaded from the web | Click **More info -> Run anyway**, or run `Unblock-File` in PowerShell. |
| Port `8080..8099` busy | Local services occupy those ports | Zero-arg `arknode` automatically falls back to an OS-assigned port, or pass `--addr 0.0.0.0:<port>` explicitly. |
| Raspberry Pi Wi-Fi will not come up (`rfkill`) | Wi-Fi radio is soft-blocked | Run `sudo rfkill unblock wifi` and restart `survival-hotspot.service` (or rerun `deploy/linux-hotspot.sh`). |
| `hostapd` or `dnsmasq` fails on port 53/67 | System `hostapd` / `dnsmasq` services auto-started on install | Run `sudo systemctl disable --now hostapd dnsmasq`, then retry. |
| `NetworkManager` reclaims `wlan0` | Interface is still managed by `NetworkManager` | Run `sudo nmcli device set wlan0 managed no` for manual mode, or use `deploy/install-pi-hotspot.sh` which writes `/etc/NetworkManager/conf.d/99-survival-guide-unmanaged.conf`. |
| `manifest` rollback or verification error | Incoming snapshot version is lower than `state.json`, tampered, or signed by a different root key | Never downgrade or mix `vN` and `vMAJOR.MINOR.PATCH` release tag schemes. Re-copy a complete newer snapshot, or pass the matching `--trust-key <base64-root-pubkey>` for custom communities. |
