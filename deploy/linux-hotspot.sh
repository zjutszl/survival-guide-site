#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

IFACE=""
IFACE_SET=0
IP="10.77.0.1"
SSID="SURVIVAL-GUIDE"
CHANNEL="6"
DATA_DIR=""
ARKNODE_BIN=""
TRUST_KEY=""
LAN_DISCOVERY=0
DRY_RUN=0
OUT_DIR=""

RUN_DIR=""
KEEP_RUN_DIR=0
HOSTAPD_PID=""
DNSMASQ_PID=""
ARKNODE_PID=""

usage() {
  cat <<'EOF'
Usage: linux-hotspot.sh [options]

Starts an open Wi-Fi access point and Captive Portal on Linux / Raspberry Pi
using hostapd, dnsmasq, and arknode.

Options:
  --iface <name>        Wireless interface (default: auto-detect /sys/class/net/*/wireless, else wlan0)
  --ip <ipv4>           Static IPv4 address for this node on a /24 subnet (default: 10.77.0.1)
  --ssid <name>         Open Wi-Fi SSID, 1-32 printable ASCII chars (default: SURVIVAL-GUIDE)
  --channel <1-13>      2.4 GHz Wi-Fi channel 1..13 (default: 6)
  --data <dir>          Node data directory or snapshot directory (default: parent of deploy/)
  --arknode <path>      Path to arknode binary (default: auto-detect)
  --trust-key <b64>     Optional base64 Ed25519 root public key override
  --lan-discovery       Enable LAN peer discovery when serving a managed data dir (state.json)
  --dry-run             Render configs and print planned commands without root or network changes
  --out-dir <dir>       Directory where rendered hostapd.conf and dnsmasq.conf are written
  -h, --help            Show this help message
EOF
}

die() {
  printf 'linux-hotspot.sh: %s\n' "$1" >&2
  exit 1
}

reject_control_chars() {
  local label="$1"
  local value="$2"
  local LC_ALL=C
  case "$value" in
    *$'\n'*|*$'\r'*|*$'\t'*)
      die "$label must not contain newline, carriage return, or tab characters"
      ;;
  esac
  if [[ "$value" =~ [[:cntrl:]] ]]; then
    die "$label must not contain control characters"
  fi
}

validate_iface() {
  local iface="$1"
  local LC_ALL=C
  reject_control_chars "--iface" "$iface"
  if [[ ! "$iface" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,14}$ ]]; then
    die "invalid --iface '$iface' (expected 1-15 chars starting with [a-zA-Z0-9] and matching [a-zA-Z0-9._-])"
  fi
}

detect_iface() {
  local LC_ALL=C
  local found=""
  local entry iface
  for entry in /sys/class/net/*/wireless; do
    if [[ -d "$entry" ]]; then
      iface="${entry%/wireless}"
      iface="${iface##*/}"
      if [[ -z "$found" || "$iface" < "$found" ]]; then
        found="$iface"
      fi
    fi
  done
  if [[ -n "$found" ]]; then
    printf '%s' "$found"
    return
  fi
  printf '%s' "wlan0"
}

validate_ip() {
  local ip="$1"
  local LC_ALL=C
  reject_control_chars "--ip" "$ip"
  if [[ ! "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
    die "invalid --ip '$ip' (expected dotted IPv4 address)"
  fi
  local o1="${BASH_REMATCH[1]}"
  local o2="${BASH_REMATCH[2]}"
  local o3="${BASH_REMATCH[3]}"
  local o4="${BASH_REMATCH[4]}"
  local part
  for part in "$o1" "$o2" "$o3" "$o4"; do
    if (( ${#part} > 1 )) && [[ "$part" == 0* ]]; then
      die "invalid --ip '$ip' (leading zeros not allowed)"
    fi
    if (( 10#$part < 0 || 10#$part > 255 )); then
      die "invalid --ip '$ip' (octet out of range 0..255)"
    fi
  done
  if (( 10#$o1 == 0 || 10#$o1 == 127 || 10#$o1 >= 224 )); then
    die "invalid --ip '$ip' (must be a non-loopback unicast IPv4 address)"
  fi
  if (( 10#$o4 == 0 || 10#$o4 == 255 )); then
    die "invalid --ip '$ip' (last octet must be 1..254)"
  fi
  IP_PREFIX="${o1}.${o2}.${o3}"
  IP_HOST="$((10#$o4))"
}

validate_channel() {
  local ch="$1"
  local LC_ALL=C
  reject_control_chars "--channel" "$ch"
  if [[ ! "$ch" =~ ^([1-9]|1[0-3])$ ]]; then
    die "invalid --channel '$ch' (expected integer 1..13)"
  fi
}

validate_ssid() {
  local ssid="$1"
  local LC_ALL=C
  reject_control_chars "--ssid" "$ssid"
  local len="${#ssid}"
  if (( len < 1 || len > 32 )); then
    die "invalid --ssid length $len (expected 1..32 ASCII bytes)"
  fi
  if [[ ! "$ssid" =~ ^[[:print:]]+$ ]]; then
    die "invalid --ssid (expected printable ASCII characters only)"
  fi
}

validate_trust_key() {
  local key="$1"
  local LC_ALL=C
  reject_control_chars "--trust-key" "$key"
  if [[ ! "$key" =~ ^[A-Za-z0-9+/]+={0,2}$ ]]; then
    die "invalid --trust-key (expected standard base64 string)"
  fi
}

replace_all() {
  local input="$1"
  local needle="$2"
  local replacement="$3"
  local out=""
  local rest="$input"
  while [[ "$rest" == *"$needle"* ]]; do
    out+="${rest%%"$needle"*}${replacement}"
    rest="${rest#*"$needle"}"
  done
  printf '%s%s' "$out" "$rest"
}

render_template() {
  local tmpl="$1"
  local dest="$2"
  local content
  content="$(cat "$tmpl")"
  content="$(replace_all "$content" "__IFACE__" "$IFACE")"
  content="$(replace_all "$content" "__SSID__" "$SSID")"
  content="$(replace_all "$content" "__CHANNEL__" "$CHANNEL")"
  content="$(replace_all "$content" "__IP__" "$IP")"
  content="$(replace_all "$content" "__DHCP_START__" "$DHCP_START")"
  content="$(replace_all "$content" "__DHCP_END__" "$DHCP_END")"
  printf '%s\n' "$content" > "$dest"
}

detect_data_dir() {
  if [[ -n "$DATA_DIR" ]]; then
    printf '%s' "$DATA_DIR"
    return
  fi
  if [[ -f "$REPO_ROOT/state.json" || -f "$REPO_ROOT/manifest.json" ]]; then
    printf '%s' "$REPO_ROOT"
    return
  fi
  if [[ -f "$REPO_ROOT/node-data/state.json" || -f "$REPO_ROOT/node-data/manifest.json" ]]; then
    printf '%s' "$REPO_ROOT/node-data"
    return
  fi
  if [[ -f "$REPO_ROOT/dist/manifest.json" ]]; then
    printf '%s' "$REPO_ROOT/dist"
    return
  fi
  printf '%s' "$REPO_ROOT"
}

detect_arknode() {
  if [[ -n "$ARKNODE_BIN" ]]; then
    if [[ "$ARKNODE_BIN" != */* ]] && command -v "$ARKNODE_BIN" >/dev/null 2>&1; then
      command -v "$ARKNODE_BIN"
      return
    fi
    printf '%s' "$ARKNODE_BIN"
    return
  fi
  local arch
  arch="$(uname -m)"
  local bin_name=""
  case "$arch" in
    x86_64|amd64) bin_name="arknode-linux-amd64" ;;
    aarch64|arm64) bin_name="arknode-linux-arm64" ;;
    armv7*|arm*) bin_name="arknode-linux-arm" ;;
  esac
  local c
  for c in \
    "$REPO_ROOT/bin/arknode" \
    "./bin/arknode" \
    "./arknode" \
    "$DATA_DIR/bin/arknode" \
    ${bin_name:+"$REPO_ROOT/bin/release/$bin_name"} \
    ${bin_name:+"$DATA_DIR/binaries/$bin_name"} \
    ${bin_name:+"$REPO_ROOT/$bin_name"}; do
    if [[ -n "$c" && -f "$c" && -x "$c" ]]; then
      printf '%s' "$c"
      return
    fi
  done
  if command -v arknode >/dev/null 2>&1; then
    c="$(command -v arknode)"
    if [[ -f "$c" && -x "$c" ]]; then
      printf '%s' "$c"
      return
    fi
  fi
  printf '%s' "$REPO_ROOT/bin/arknode"
}

cleanup() {
  local rc=$?
  for pid_var in ARKNODE_PID DNSMASQ_PID HOSTAPD_PID; do
    local pid="${!pid_var:-}"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  if (( DRY_RUN == 0 )); then
    ip addr del "${IP}/24" dev "$IFACE" >/dev/null 2>&1 || true
  fi
  if (( KEEP_RUN_DIR == 0 )) && [[ -n "$RUN_DIR" && -d "$RUN_DIR" ]]; then
    rm -rf "$RUN_DIR"
  fi
  exit "$rc"
}

while (( $# > 0 )); do
  case "$1" in
    --iface)
      (( $# >= 2 )) || die "missing value for --iface"
      IFACE="$2"
      IFACE_SET=1
      shift 2
      ;;
    --ip)
      (( $# >= 2 )) || die "missing value for --ip"
      IP="$2"
      shift 2
      ;;
    --ssid)
      (( $# >= 2 )) || die "missing value for --ssid"
      SSID="$2"
      shift 2
      ;;
    --channel)
      (( $# >= 2 )) || die "missing value for --channel"
      CHANNEL="$2"
      shift 2
      ;;
    --data)
      (( $# >= 2 )) || die "missing value for --data"
      DATA_DIR="$2"
      shift 2
      ;;
    --arknode)
      (( $# >= 2 )) || die "missing value for --arknode"
      ARKNODE_BIN="$2"
      shift 2
      ;;
    --trust-key)
      (( $# >= 2 )) || die "missing value for --trust-key"
      TRUST_KEY="$2"
      shift 2
      ;;
    --out-dir)
      (( $# >= 2 )) || die "missing value for --out-dir"
      OUT_DIR="$2"
      shift 2
      ;;
    --lan-discovery)
      LAN_DISCOVERY=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

if (( IFACE_SET == 0 )); then
  IFACE="$(detect_iface)"
fi
DATA_DIR="$(detect_data_dir)"
validate_iface "$IFACE"
validate_ip "$IP"
validate_channel "$CHANNEL"
validate_ssid "$SSID"
reject_control_chars "--data" "$DATA_DIR"
if [[ -n "$ARKNODE_BIN" ]]; then
  reject_control_chars "--arknode" "$ARKNODE_BIN"
fi
if [[ -n "$OUT_DIR" ]]; then
  reject_control_chars "--out-dir" "$OUT_DIR"
fi
if [[ -n "$TRUST_KEY" ]]; then
  validate_trust_key "$TRUST_KEY"
fi

# Pick a DHCP pool on the same /24 subnet that excludes the node's own IP.
if (( IP_HOST < 10 || IP_HOST > 250 )); then
  DHCP_START="${IP_PREFIX}.10"
  DHCP_END="${IP_PREFIX}.250"
elif (( IP_HOST <= 129 )); then
  DHCP_START="${IP_PREFIX}.$((IP_HOST + 1))"
  DHCP_END="${IP_PREFIX}.250"
else
  DHCP_START="${IP_PREFIX}.10"
  DHCP_END="${IP_PREFIX}.$((IP_HOST - 1))"
fi

HOSTAPD_TMPL="$SCRIPT_DIR/hostapd.conf.tmpl"
DNSMASQ_TMPL="$SCRIPT_DIR/dnsmasq.conf.tmpl"
[[ -f "$HOSTAPD_TMPL" ]] || die "missing template: $HOSTAPD_TMPL"
[[ -f "$DNSMASQ_TMPL" ]] || die "missing template: $DNSMASQ_TMPL"

if [[ -n "$OUT_DIR" ]]; then
  mkdir -p "$OUT_DIR"
  RUN_DIR="$OUT_DIR"
  KEEP_RUN_DIR=1
else
  RUN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/survival-hotspot.XXXXXX")"
  if (( DRY_RUN == 1 )); then
    KEEP_RUN_DIR=1
  fi
fi

HOSTAPD_CONF="$RUN_DIR/hostapd.conf"
DNSMASQ_CONF="$RUN_DIR/dnsmasq.conf"
render_template "$HOSTAPD_TMPL" "$HOSTAPD_CONF"
render_template "$DNSMASQ_TMPL" "$DNSMASQ_CONF"

RESOLVED_ARKNODE="$(detect_arknode)"
SERVE_ARGS=(serve --captive-portal --data "$DATA_DIR" --addr "${IP}:80")
if (( LAN_DISCOVERY == 1 )); then
  if [[ -f "$DATA_DIR/state.json" ]]; then
    SERVE_ARGS+=(--lan-discovery)
  else
    printf 'linux-hotspot.sh: warning: ignoring --lan-discovery because %s/state.json does not exist (flat read-only snapshot)\n' "$DATA_DIR" >&2
  fi
fi
if [[ -n "$TRUST_KEY" ]]; then
  SERVE_ARGS+=(--trust-key "$TRUST_KEY")
fi

if (( DRY_RUN == 1 )); then
  printf 'Dry run complete. Rendered configs:\n'
  printf '  %s\n' "$HOSTAPD_CONF"
  printf '  %s\n' "$DNSMASQ_CONF"
  printf '\nPlanned commands:\n'
  printf '  ip link set %q up\n' "$IFACE"
  printf '  ip addr flush dev %q\n' "$IFACE"
  printf '  ip addr add %q dev %q\n' "${IP}/24" "$IFACE"
  printf '  hostapd %q\n' "$HOSTAPD_CONF"
  printf '  dnsmasq -k -C %q --pid-file=%q\n' "$DNSMASQ_CONF" "$RUN_DIR/dnsmasq.pid"
  printf '  %q' "$RESOLVED_ARKNODE"
  for arg in "${SERVE_ARGS[@]}"; do
    printf ' %q' "$arg"
  done
  printf '\n'
  exit 0
fi

if [[ "$(uname -s)" != "Linux" ]]; then
  die "live hotspot mode supports Linux / Raspberry Pi only (use --dry-run to preview configs)"
fi
if (( EUID != 0 )); then
  die "live hotspot mode requires root (run with sudo or pass --dry-run)"
fi
for tool in ip hostapd dnsmasq; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done
if [[ ! -f "$RESOLVED_ARKNODE" || ! -x "$RESOLVED_ARKNODE" ]]; then
  die "arknode binary not found or not executable: $RESOLVED_ARKNODE (build with: make build-node KEYS_DIR=keys/local, or pass --arknode <path>)"
fi
if [[ ! -f "$DATA_DIR/state.json" && ! -f "$DATA_DIR/manifest.json" ]]; then
  die "no state.json or manifest.json found in $DATA_DIR (build with: make build-site KEYS_DIR=keys/local and pass --data ./dist, or clone with ./bin/arknode clone ...)"
fi

trap cleanup EXIT INT TERM

ip link set "$IFACE" up
ip addr flush dev "$IFACE"
ip addr add "${IP}/24" dev "$IFACE"

hostapd "$HOSTAPD_CONF" &
HOSTAPD_PID=$!

dnsmasq -k -C "$DNSMASQ_CONF" --pid-file="$RUN_DIR/dnsmasq.pid" &
DNSMASQ_PID=$!

sleep 0.5
kill -0 "$HOSTAPD_PID" 2>/dev/null || die "hostapd failed to start (if NetworkManager manages $IFACE, run: nmcli device set $IFACE managed no)"
kill -0 "$DNSMASQ_PID" 2>/dev/null || die "dnsmasq failed to start (check that port 53/67 is free on $IFACE)"

printf 'Hotspot active:\n'
printf '  SSID: %s (open Wi-Fi)\n' "$SSID"
printf '  URL:  http://%s/\n' "$IP"
printf '  Ctrl+C to stop hotspot and restore interface.\n'

"$RESOLVED_ARKNODE" qr --url "http://${IP}/" --ssid "$SSID" || true

"$RESOLVED_ARKNODE" "${SERVE_ARGS[@]}" &
ARKNODE_PID=$!
wait "$ARKNODE_PID"
