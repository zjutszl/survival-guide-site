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
DATA_SET=0
ARKNODE_BIN=""
ARKNODE_SET=0
TRUST_KEY=""
TRUST_KEY_SET=0
INSTALL_DIR="/opt/survival-guide"
DRY_RUN=0
OUT_DIR=""
OUT_DIR_SET=0

SERVICE_NAME="survival-hotspot.service"
SERVICE_PATH="/etc/systemd/system/${SERVICE_NAME}"
NM_CONF_DIR="/etc/NetworkManager/conf.d"
NM_CONF_NAME="99-survival-guide-unmanaged.conf"
NM_CONF_PATH="${NM_CONF_DIR}/${NM_CONF_NAME}"

STAGE_DIR=""
BACKUP_DIR=""

usage() {
  cat <<'EOF'
Usage: install-pi-hotspot.sh [options]

Zero-argument Raspberry Pi / Linux installer that verifies the Survival Guide
snapshot, installs it under /opt/survival-guide, keeps NetworkManager off the
hotspot interface, and enables a self-healing systemd service running
linux-hotspot.sh with captive portal and LAN peer discovery.

Options:
  --iface <name>        Wireless interface (default: auto-detect /sys/class/net/*/wireless)
  --ip <ipv4>           Static IPv4 address on a /24 subnet (default: 10.77.0.1)
  --ssid <name>         Open Wi-Fi SSID, 1-32 printable ASCII chars (default: SURVIVAL-GUIDE)
  --channel <1-13>      2.4 GHz Wi-Fi channel 1..13 (default: 6)
  --data <dir>          Source node data directory (state.json) or flat snapshot directory
  --arknode <path>      Path to arknode binary (default: auto-detect)
  --trust-key <b64>     Explicit base64 Ed25519 root public key override (never auto-read from disk)
  --install-dir <dir>   Target installation directory (default: /opt/survival-guide)
  --dry-run             Render unit and NetworkManager configs without root or system changes
  --out-dir <dir>       Directory where dry-run rendered configs are written
  -h, --help            Show this help message
EOF
}

die() {
  printf 'install-pi-hotspot.sh: %s\n' "$1" >&2
  exit 1
}

cleanup() {
  local rc=$?
  if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR"
  fi
  if (( rc != 0 )) && [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" && ! -e "$INSTALL_DIR/data" ]]; then
    mv "$BACKUP_DIR" "$INSTALL_DIR/data" || true
  fi
  exit "$rc"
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

validate_non_empty_path() {
  local label="$1"
  local value="$2"
  reject_control_chars "$label" "$value"
  if [[ -z "$value" ]]; then
    die "$label must not be empty"
  fi
}

validate_install_dir() {
  local dir="$1"
  local LC_ALL=C
  reject_control_chars "--install-dir" "$dir"
  if [[ -z "$dir" ]]; then
    die "--install-dir must not be empty"
  fi
  if [[ "$dir" != /* ]]; then
    die "invalid --install-dir '$dir' (must be an absolute path starting with /)"
  fi
  if [[ ! "$dir" =~ ^[a-zA-Z0-9/._+-]+$ ]]; then
    die "invalid --install-dir '$dir' (must not contain spaces or shell/systemd metacharacters)"
  fi
  case "$dir" in
    *//*)
      die "invalid --install-dir '$dir' (must not contain repeated slashes)"
      ;;
  esac
  case "/${dir}/" in
    */../*|*/./*)
      die "invalid --install-dir '$dir' (must not contain . or .. segments)"
      ;;
  esac
  local trimmed="$dir"
  while [[ "$trimmed" != "/" && "$trimmed" == */ ]]; do
    trimmed="${trimmed%/}"
  done
  case "$trimmed" in
    /|/bin|/boot|/dev|/etc|/home|/lib|/lib64|/media|/mnt|/opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/var)
      die "invalid --install-dir '$dir' (refusing to target system root directory)"
      ;;
  esac
  INSTALL_DIR="$trimmed"
}

validate_iface() {
  local iface="$1"
  local LC_ALL=C
  reject_control_chars "--iface" "$iface"
  if [[ ! "$iface" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,14}$ ]]; then
    die "invalid --iface '$iface' (expected 1-15 chars starting with [a-zA-Z0-9] and matching [a-zA-Z0-9._-])"
  fi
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

systemd_escape_arg() {
  local s="$1"
  # Escape systemd specifier '%' -> '%%' and environment expansion '$' -> '$$'.
  s="$(replace_all "$s" "%" "%%")"
  s="$(replace_all "$s" '$' '$$')"
  case "$s" in
    *" "*|*'"'*|*\\*|*"'"*|*";"*)
      s="$(replace_all "$s" '\' '\\')"
      s="$(replace_all "$s" '"' '\"')"
      printf '"%s"' "$s"
      ;;
    *)
      printf '%s' "$s"
      ;;
  esac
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
  printf '%s' "$found"
}

detect_data_dir() {
  if [[ -n "$DATA_DIR" ]]; then
    printf '%s' "$DATA_DIR"
    return
  fi
  if [[ -f "$REPO_ROOT/state.json" ]]; then
    printf '%s' "$REPO_ROOT"
    return
  fi
  if [[ "$(basename "$(dirname "$REPO_ROOT")")" == "snapshots" && -f "$REPO_ROOT/../../state.json" ]]; then
    (cd "$REPO_ROOT/../.." && pwd)
    return
  fi
  if [[ -f "$REPO_ROOT/manifest.json" ]]; then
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
  if [[ -f "$REPO_ROOT/data/state.json" ]]; then
    printf '%s' "$REPO_ROOT/data"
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
    "$REPO_ROOT/../../../bin/arknode" \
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

validate_no_symlink_components() {
  local root="$1"
  local rel="$2"
  local cur="$root"
  local rest="$rel"
  local seg=""
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == */* ]]; then
      seg="${rest%%/*}"
      rest="${rest#*/}"
    else
      seg="$rest"
      rest=""
    fi
    if [[ -z "$seg" ]]; then
      continue
    fi
    cur="${cur}/${seg}"
    if [[ -L "$cur" ]]; then
      die "symlink component rejected in active snapshot path: $cur"
    fi
  done
}

canon_path() {
  local p="$1"
  if [[ -d "$p" ]]; then
    (cd "$p" && pwd -P)
  elif [[ -e "$p" ]]; then
    local dir base
    dir="$(dirname "$p")"
    base="$(basename "$p")"
    printf '%s/%s' "$(cd "$dir" && pwd -P)" "$base"
  else
    printf '%s' "$p"
  fi
}

read_active_dir_from_state() {
  local state_file="$1"
  local rel=""
  rel="$(tr -d '\r\n' < "$state_file" | sed -n 's/.*"active_dir"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  if [[ -z "$rel" ]]; then
    return 1
  fi
  case "$rel" in
    ""|*..*|/*|*\\*|./*|*/.|.)
      return 1
      ;;
  esac
  printf '%s' "$rel"
}

read_locales_from_state() {
  local state_file="$1"
  local arr=""
  arr="$(tr -d '\r\n' < "$state_file" | sed -n 's/.*"locales"[[:space:]]*:[[:space:]]*\[\([^]]*\)\].*/\1/p' | head -n 1)"
  if [[ -z "$arr" ]]; then
    return 0
  fi
  printf '%s' "$arr" | sed 's/"//g; s/[[:space:]]//g; s/,,*/,/g; s/^,//; s/,$//'
}

validate_locales_csv() {
  local csv="$1"
  local LC_ALL=C
  if [[ ! "$csv" =~ ^[a-zA-Z0-9,_-]+$ ]]; then
    die "invalid locales list in state.json: '$csv'"
  fi
}

render_nm_conf() {
  local dest="$1"
  cat > "$dest" <<EOF
[keyfile]
unmanaged-devices=interface-name:${IFACE}
EOF
}

render_systemd_unit() {
  local dest="$1"
  local escaped_ssid
  escaped_ssid="$(systemd_escape_arg "$SSID")"
  local exec_line="/usr/bin/env bash ${INSTALL_DIR}/deploy/linux-hotspot.sh --iface ${IFACE} --ip ${IP} --ssid ${escaped_ssid} --channel ${CHANNEL} --data ${INSTALL_DIR}/data --arknode ${INSTALL_DIR}/bin/arknode --lan-discovery"
  if [[ -n "$TRUST_KEY" ]]; then
    exec_line+=" --trust-key ${TRUST_KEY}"
  fi
  cat > "$dest" <<EOF
[Unit]
Description=Doomsday Survival Guide Offline Hotspot
After=network.target NetworkManager.service
Wants=network.target

[Service]
Type=simple
ExecStart=${exec_line}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
}

check_missing_packages() {
  local tool
  local out=()
  for tool in ip hostapd dnsmasq; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      case "$tool" in
        ip) out+=("iproute2") ;;
        hostapd) out+=("hostapd") ;;
        dnsmasq) out+=("dnsmasq") ;;
      esac
    fi
  done
  if (( ${#out[@]} > 0 )); then
    printf '%s\n' "${out[@]}"
  fi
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
      DATA_SET=1
      shift 2
      ;;
    --arknode)
      (( $# >= 2 )) || die "missing value for --arknode"
      ARKNODE_BIN="$2"
      ARKNODE_SET=1
      shift 2
      ;;
    --trust-key)
      (( $# >= 2 )) || die "missing value for --trust-key"
      TRUST_KEY="$2"
      TRUST_KEY_SET=1
      shift 2
      ;;
    --install-dir)
      (( $# >= 2 )) || die "missing value for --install-dir"
      INSTALL_DIR="$2"
      shift 2
      ;;
    --out-dir)
      (( $# >= 2 )) || die "missing value for --out-dir"
      OUT_DIR="$2"
      OUT_DIR_SET=1
      shift 2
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

# 1. Strict validation of all inputs BEFORE any filesystem or /etc mutations.
validate_install_dir "$INSTALL_DIR"
if (( DATA_SET == 1 )); then
  validate_non_empty_path "--data" "$DATA_DIR"
fi
if (( ARKNODE_SET == 1 )); then
  validate_non_empty_path "--arknode" "$ARKNODE_BIN"
fi
if (( OUT_DIR_SET == 1 )); then
  validate_non_empty_path "--out-dir" "$OUT_DIR"
fi
if (( TRUST_KEY_SET == 1 )); then
  validate_trust_key "$TRUST_KEY"
fi
validate_ip "$IP"
validate_channel "$CHANNEL"
validate_ssid "$SSID"

if (( IFACE_SET == 0 )); then
  IFACE="$(detect_iface)"
  if [[ -z "$IFACE" ]]; then
    if (( DRY_RUN == 1 )) || [[ "$(uname -s)" != "Linux" ]]; then
      IFACE="wlan0"
    else
      die "no wireless interface detected under /sys/class/net/*/wireless (pass --iface <name>)"
    fi
  fi
fi
validate_iface "$IFACE"

DATA_DIR="$(detect_data_dir)"
validate_non_empty_path "--data" "$DATA_DIR"
RESOLVED_ARKNODE="$(detect_arknode)"
validate_non_empty_path "--arknode" "$RESOLVED_ARKNODE"

# Determine source data layout (managed state.json vs flat manifest.json).
DATA_MODE="unknown"
VERIFY_DIR=""
STATE_LOCALES=""
HAS_BINARIES=0
if [[ -f "$DATA_DIR/state.json" && ! -L "$DATA_DIR/state.json" ]]; then
  DATA_MODE="managed"
  if ACTIVE_REL="$(read_active_dir_from_state "$DATA_DIR/state.json")"; then
    VERIFY_DIR="$DATA_DIR/$ACTIVE_REL"
    validate_no_symlink_components "$DATA_DIR" "$ACTIVE_REL"
    if [[ -e "$VERIFY_DIR" || -L "$VERIFY_DIR" ]]; then
      DATA_DIR_CANON="$(canon_path "$DATA_DIR")"
      VERIFY_DIR_CANON="$(canon_path "$VERIFY_DIR")"
      if [[ "$VERIFY_DIR_CANON" != "${DATA_DIR_CANON}/"* ]]; then
        die "active snapshot directory escapes $DATA_DIR: $VERIFY_DIR"
      fi
    fi
    STATE_LOCALES="$(read_locales_from_state "$DATA_DIR/state.json")"
    if [[ -n "$STATE_LOCALES" ]]; then
      validate_locales_csv "$STATE_LOCALES"
    fi
    if [[ -d "$VERIFY_DIR/binaries" ]]; then
      HAS_BINARIES=1
    fi
  fi
elif [[ -f "$DATA_DIR/manifest.json" && ! -L "$DATA_DIR/manifest.json" ]]; then
  DATA_MODE="flat"
  VERIFY_DIR="$DATA_DIR"
  if [[ -d "$DATA_DIR/binaries" ]]; then
    HAS_BINARIES=1
  fi
fi

VERIFY_ARGS=(verify --dir "${VERIFY_DIR:-$DATA_DIR}")
if [[ -n "$STATE_LOCALES" ]]; then
  VERIFY_ARGS+=(--locales "$STATE_LOCALES")
fi
if [[ -n "$TRUST_KEY" ]]; then
  VERIFY_ARGS+=(--trust-key "$TRUST_KEY")
fi

# Dry-run: render NetworkManager drop-in and systemd unit without root or system changes.
if (( DRY_RUN == 1 )); then
  if [[ -n "$OUT_DIR" ]]; then
    mkdir -p "$OUT_DIR"
    PREVIEW_DIR="$OUT_DIR"
  else
    PREVIEW_DIR="$(mktemp -d "${TMPDIR:-/tmp}/survival-pi-preview.XXXXXX")"
  fi
  NM_OUT="${PREVIEW_DIR}/${NM_CONF_NAME}"
  UNIT_OUT="${PREVIEW_DIR}/${SERVICE_NAME}"
  render_nm_conf "$NM_OUT"
  render_systemd_unit "$UNIT_OUT"

  printf 'Dry run complete. Rendered configs:\n'
  printf '  %s\n' "$NM_OUT"
  printf '  %s\n' "$UNIT_OUT"
  printf '\nDetected settings:\n'
  printf '  iface=%s ip=%s ssid=%s channel=%s\n' "$IFACE" "$IP" "$SSID" "$CHANNEL"
  printf '  install-dir=%s\n' "$INSTALL_DIR"
  printf '  data=%s (mode=%s binaries=%s)\n' "$DATA_DIR" "$DATA_MODE" "$HAS_BINARIES"
  printf '  arknode=%s\n' "$RESOLVED_ARKNODE"
  if [[ -z "$TRUST_KEY" ]]; then
    printf '  trust-key=(compiled-in pin; pass --trust-key <base64-pubkey> if unpinned)\n'
  else
    printf '  trust-key=(explicitly provided)\n'
  fi
  printf '\nPlanned commands:\n'
  printf '  %q' "$RESOLVED_ARKNODE"
  for arg in "${VERIFY_ARGS[@]}"; do
    printf ' %q' "$arg"
  done
  printf '\n'
  printf '  mkdir -p %q %q %q\n' "$INSTALL_DIR" "$INSTALL_DIR/bin" "$INSTALL_DIR/deploy"
  printf '  install -m 0755 %q %q\n' "$RESOLVED_ARKNODE" "$INSTALL_DIR/bin/arknode"
  if [[ "$DATA_MODE" == "flat" ]]; then
    CLONE_PREVIEW=("$RESOLVED_ARKNODE" clone --from "$DATA_DIR" --data "$INSTALL_DIR/data")
    if (( HAS_BINARIES == 1 )); then
      CLONE_PREVIEW+=(--with-binaries)
    fi
    if [[ -n "$TRUST_KEY" ]]; then
      CLONE_PREVIEW+=(--trust-key "$TRUST_KEY")
    fi
    printf ' '
    for arg in "${CLONE_PREVIEW[@]}"; do
      printf ' %q' "$arg"
    done
    printf '\n'
  else
    printf '  cp -a %q %q\n' "$DATA_DIR/." "$INSTALL_DIR/data/"
  fi
  printf '  rfkill unblock wifi || true\n'
  printf '  systemctl disable --now hostapd dnsmasq || true\n'
  printf '  install -m 0644 %q %q\n' "$NM_OUT" "$NM_CONF_PATH"
  printf '  nmcli general reload || systemctl reload NetworkManager || true\n'
  printf '  install -m 0644 %q %q\n' "$UNIT_OUT" "$SERVICE_PATH"
  printf '  systemctl daemon-reload && systemctl enable %q && systemctl restart %q\n' "$SERVICE_NAME" "$SERVICE_NAME"
  printf '\nRollback command:\n'
  printf '  sudo bash %q\n' "$INSTALL_DIR/deploy/uninstall-pi-hotspot.sh"
  exit 0
fi

# 2. Live mode preflight checks (ALL must pass BEFORE mutating /opt or /etc).
if [[ "$(uname -s)" != "Linux" ]]; then
  die "live install mode supports Linux / Raspberry Pi only (use --dry-run to preview configs)"
fi
if (( EUID != 0 )); then
  die "live install mode requires root (run with sudo or pass --dry-run)"
fi
if [[ ! -d "/sys/class/net/${IFACE}" ]]; then
  die "network interface not found: ${IFACE}"
fi
for req_file in \
  linux-hotspot.sh \
  hostapd.conf.tmpl \
  dnsmasq.conf.tmpl \
  install-pi-hotspot.sh \
  uninstall-pi-hotspot.sh; do
  if [[ ! -f "$SCRIPT_DIR/$req_file" ]]; then
    die "missing required deploy file: $SCRIPT_DIR/$req_file"
  fi
done
if [[ ! -f "$RESOLVED_ARKNODE" || ! -x "$RESOLVED_ARKNODE" ]]; then
  die "arknode binary not found or not executable: $RESOLVED_ARKNODE (build with: make build-node KEYS_DIR=keys/local, or pass --arknode <path>)"
fi
if [[ "$DATA_MODE" == "unknown" ]]; then
  die "no state.json or manifest.json found in $DATA_DIR (pass --data <dir>)"
fi
if [[ "$DATA_MODE" == "managed" ]]; then
  if [[ -z "$VERIFY_DIR" || -L "$VERIFY_DIR" || ! -d "$VERIFY_DIR" || ! -f "$VERIFY_DIR/manifest.json" || -L "$VERIFY_DIR/manifest.json" ]]; then
    die "invalid or missing active snapshot directory declared by $DATA_DIR/state.json"
  fi
  DATA_DIR_CANON="$(canon_path "$DATA_DIR")"
  VERIFY_DIR_CANON="$(canon_path "$VERIFY_DIR")"
  if [[ "$VERIFY_DIR_CANON" != "${DATA_DIR_CANON}/"* ]]; then
    die "active snapshot directory escapes $DATA_DIR: $VERIFY_DIR"
  fi
fi

# Never auto-load root.pub.b64 from disk: rely strictly on compiled-in pin or explicit --trust-key.
if ! "$RESOLVED_ARKNODE" "${VERIFY_ARGS[@]}"; then
  die "snapshot verification failed before making system changes; pass --trust-key <base64-pubkey> or build with KEYS_DIR=<keys-dir>"
fi

if ! command -v systemctl >/dev/null 2>&1; then
  die "required tool not found: systemctl (systemd is required; use deploy/linux-hotspot.sh directly instead)"
fi

MISSING_PKGS=()
while IFS= read -r pkg; do
  if [[ -n "$pkg" ]]; then
    MISSING_PKGS+=("$pkg")
  fi
done < <(check_missing_packages)

if (( ${#MISSING_PKGS[@]} > 0 )); then
  if ! command -v apt-get >/dev/null 2>&1; then
    die "missing required packages: ${MISSING_PKGS[*]} (apt-get unavailable; install manually before re-running)"
  fi
  printf 'Installing missing packages: %s\n' "${MISSING_PKGS[*]}"
  apt-get update -qq || printf 'install-pi-hotspot.sh: warning: apt-get update failed; trying local apt cache\n' >&2
  if ! DEBIAN_FRONTEND=noninteractive apt-get install -y "${MISSING_PKGS[@]}"; then
    die "missing required packages could not be installed: ${MISSING_PKGS[*]} (if offline, install them manually and re-run)"
  fi
  STILL_MISSING=()
  while IFS= read -r pkg; do
    if [[ -n "$pkg" ]]; then
      STILL_MISSING+=("$pkg")
    fi
  done < <(check_missing_packages)
  if (( ${#STILL_MISSING[@]} > 0 )); then
    die "required packages still missing after apt-get install: ${STILL_MISSING[*]}"
  fi
fi

# 3. Install files cleanly into $INSTALL_DIR.
trap cleanup EXIT

mkdir -p "$INSTALL_DIR" "$INSTALL_DIR/bin" "$INSTALL_DIR/deploy"

SRC_BIN_CANON="$(canon_path "$RESOLVED_ARKNODE")"
DST_BIN_CANON="$(canon_path "$INSTALL_DIR/bin/arknode")"
if [[ "$SRC_BIN_CANON" != "$DST_BIN_CANON" ]]; then
  install -m 0755 "$RESOLVED_ARKNODE" "$INSTALL_DIR/bin/arknode"
fi

SRC_DEPLOY_CANON="$(canon_path "$SCRIPT_DIR")"
DST_DEPLOY_CANON="$(canon_path "$INSTALL_DIR/deploy")"
if [[ "$SRC_DEPLOY_CANON" != "$DST_DEPLOY_CANON" ]]; then
  install -m 0755 "$SCRIPT_DIR/linux-hotspot.sh" "$INSTALL_DIR/deploy/linux-hotspot.sh"
  install -m 0755 "$SCRIPT_DIR/install-pi-hotspot.sh" "$INSTALL_DIR/deploy/install-pi-hotspot.sh"
  install -m 0755 "$SCRIPT_DIR/uninstall-pi-hotspot.sh" "$INSTALL_DIR/deploy/uninstall-pi-hotspot.sh"
  install -m 0644 "$SCRIPT_DIR/hostapd.conf.tmpl" "$INSTALL_DIR/deploy/hostapd.conf.tmpl"
  install -m 0644 "$SCRIPT_DIR/dnsmasq.conf.tmpl" "$INSTALL_DIR/deploy/dnsmasq.conf.tmpl"
  if [[ -f "$SCRIPT_DIR/QUICKSTART.md" ]]; then
    install -m 0644 "$SCRIPT_DIR/QUICKSTART.md" "$INSTALL_DIR/deploy/QUICKSTART.md"
  fi
  if [[ -f "$SCRIPT_DIR/QUICKSTART.zh-CN.md" ]]; then
    install -m 0644 "$SCRIPT_DIR/QUICKSTART.zh-CN.md" "$INSTALL_DIR/deploy/QUICKSTART.zh-CN.md"
  fi
fi

SRC_DATA_CANON="$(canon_path "$DATA_DIR")"
DST_DATA_CANON="$(canon_path "$INSTALL_DIR/data")"
if [[ "$SRC_DATA_CANON" != "$DST_DATA_CANON" ]]; then
  STAGE_DIR="$INSTALL_DIR/data.new.$$"
  rm -rf "$STAGE_DIR"
  mkdir -p "$STAGE_DIR"
  if [[ "$DATA_MODE" == "managed" ]]; then
    cp -a "$DATA_DIR/." "$STAGE_DIR/"
  else
    CLONE_ARGS=(clone --from "$DATA_DIR" --data "$STAGE_DIR")
    if (( HAS_BINARIES == 1 )); then
      CLONE_ARGS+=(--with-binaries)
    fi
    if [[ -n "$TRUST_KEY" ]]; then
      CLONE_ARGS+=(--trust-key "$TRUST_KEY")
    fi
    "$INSTALL_DIR/bin/arknode" "${CLONE_ARGS[@]}"
  fi

  BACKUP_DIR="$INSTALL_DIR/data.old.$$"
  rm -rf "$BACKUP_DIR"
  if [[ -e "$INSTALL_DIR/data" ]]; then
    mv "$INSTALL_DIR/data" "$BACKUP_DIR"
  fi
  mv "$STAGE_DIR" "$INSTALL_DIR/data"
  STAGE_DIR=""
  rm -rf "$BACKUP_DIR"
  BACKUP_DIR=""
fi

# 4. Prepare Wi-Fi, NetworkManager drop-in, and systemd unit.
if command -v rfkill >/dev/null 2>&1; then
  rfkill unblock wifi >/dev/null 2>&1 || true
fi
systemctl disable --now hostapd dnsmasq >/dev/null 2>&1 || true

if command -v NetworkManager >/dev/null 2>&1 || command -v nmcli >/dev/null 2>&1 || [[ -d "$NM_CONF_DIR" ]]; then
  mkdir -p "$NM_CONF_DIR"
  TMP_NM="$(mktemp "${TMPDIR:-/tmp}/survival-nm.XXXXXX")"
  render_nm_conf "$TMP_NM"
  install -m 0644 "$TMP_NM" "$NM_CONF_PATH"
  rm -f "$TMP_NM"
  if command -v nmcli >/dev/null 2>&1; then
    nmcli general reload >/dev/null 2>&1 || systemctl reload NetworkManager >/dev/null 2>&1 || true
    nmcli device set "$IFACE" managed no >/dev/null 2>&1 || true
  else
    systemctl reload NetworkManager >/dev/null 2>&1 || true
  fi
fi

mkdir -p /etc/systemd/system
TMP_UNIT="$(mktemp "${TMPDIR:-/tmp}/survival-unit.XXXXXX")"
render_systemd_unit "$TMP_UNIT"
install -m 0644 "$TMP_UNIT" "$SERVICE_PATH"
rm -f "$TMP_UNIT"

systemctl daemon-reload
systemctl enable "$SERVICE_NAME"
systemctl restart "$SERVICE_NAME"

printf '\nSurvival Guide hotspot installed and started:\n'
printf '  Service: %s\n' "$SERVICE_NAME"
printf '  IFace:   %s\n' "$IFACE"
printf '  SSID:    %s (open Wi-Fi)\n' "$SSID"
printf '  URL:     http://%s/\n' "$IP"
printf '  Data:    %s/data\n' "$INSTALL_DIR"
printf '  Logs:    sudo journalctl -u %s -f\n' "$SERVICE_NAME"
printf '  Rollback: sudo bash %s/deploy/uninstall-pi-hotspot.sh\n\n' "$INSTALL_DIR"

"$INSTALL_DIR/bin/arknode" qr --url "http://${IP}/" --ssid "$SSID" || true
