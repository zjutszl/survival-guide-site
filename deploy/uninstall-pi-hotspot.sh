#!/usr/bin/env bash
set -euo pipefail

IFACE=""
IFACE_SET=0
IP="10.77.0.1"
INSTALL_DIR="/opt/survival-guide"
PURGE=0
DRY_RUN=0

SERVICE_NAME="survival-hotspot.service"
SERVICE_PATH="/etc/systemd/system/${SERVICE_NAME}"
NM_CONF_PATH="/etc/NetworkManager/conf.d/99-survival-guide-unmanaged.conf"

usage() {
  cat <<'EOF'
Usage: uninstall-pi-hotspot.sh [options]

Idempotently removes the Survival Guide hotspot systemd service and
NetworkManager unmanaged-device drop-in, reloads both daemons, and flushes
the hotspot IPv4 address from the wireless interface. Preserves
/opt/survival-guide/data unless --purge is passed.

Options:
  --iface <name>        Wireless interface (default: read from NM drop-in, auto-detect, else wlan0)
  --ip <ipv4>           Hotspot IPv4 address to remove from interface (default: 10.77.0.1)
  --install-dir <dir>   Installation directory (default: /opt/survival-guide)
  --purge               Also remove the entire install directory including data/
  --dry-run             Print planned actions without root or system changes
  -h, --help            Show this help message
EOF
}

die() {
  printf 'uninstall-pi-hotspot.sh: %s\n' "$1" >&2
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

detect_iface() {
  local LC_ALL=C
  if [[ -f "$NM_CONF_PATH" ]]; then
    local saved=""
    saved="$(sed -n 's/^unmanaged-devices=interface-name://p' "$NM_CONF_PATH" | head -n 1 | tr -d '\r\n')"
    if [[ "$saved" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,14}$ ]]; then
      printf '%s' "$saved"
      return
    fi
  fi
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
    --install-dir)
      (( $# >= 2 )) || die "missing value for --install-dir"
      INSTALL_DIR="$2"
      shift 2
      ;;
    --purge)
      PURGE=1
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

validate_install_dir "$INSTALL_DIR"
validate_ip "$IP"
if (( IFACE_SET == 0 )); then
  IFACE="$(detect_iface)"
fi
validate_iface "$IFACE"

if (( DRY_RUN == 1 )); then
  printf 'Dry run complete. Planned commands:\n'
  printf '  systemctl disable --now %q || true\n' "$SERVICE_NAME"
  printf '  rm -f %q %q\n' "$SERVICE_PATH" "$NM_CONF_PATH"
  printf '  systemctl daemon-reload || true\n'
  printf '  systemctl reset-failed %q || true\n' "$SERVICE_NAME"
  printf '  nmcli general reload || systemctl reload NetworkManager || true\n'
  printf '  nmcli device set %q managed yes || true\n' "$IFACE"
  printf '  ip addr del %q dev %q || true\n' "${IP}/24" "$IFACE"
  if (( PURGE == 1 )); then
    printf '  rm -rf %q\n' "$INSTALL_DIR"
  else
    printf '  # preserve %s/data (pass --purge to remove %s)\n' "$INSTALL_DIR" "$INSTALL_DIR"
  fi
  exit 0
fi

if [[ "$(uname -s)" != "Linux" ]]; then
  die "live uninstall mode supports Linux / Raspberry Pi only (use --dry-run to preview actions)"
fi
if (( EUID != 0 )); then
  die "live uninstall mode requires root (run with sudo or pass --dry-run)"
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
fi

rm -f "$SERVICE_PATH" "$NM_CONF_PATH"

if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl reset-failed "$SERVICE_NAME" >/dev/null 2>&1 || true
fi

if command -v nmcli >/dev/null 2>&1; then
  nmcli general reload >/dev/null 2>&1 || systemctl reload NetworkManager >/dev/null 2>&1 || true
  nmcli device set "$IFACE" managed yes >/dev/null 2>&1 || true
elif command -v systemctl >/dev/null 2>&1; then
  systemctl reload NetworkManager >/dev/null 2>&1 || true
fi

if command -v ip >/dev/null 2>&1; then
  ip addr del "${IP}/24" dev "$IFACE" >/dev/null 2>&1 || true
fi

if (( PURGE == 1 )); then
  rm -rf "$INSTALL_DIR"
  printf 'Uninstalled %s, restored Wi-Fi management on %s, and purged %s.\n' "$SERVICE_NAME" "$IFACE" "$INSTALL_DIR"
else
  printf 'Uninstalled %s, restored Wi-Fi management on %s, and preserved %s/data (pass --purge to delete).\n' "$SERVICE_NAME" "$IFACE" "$INSTALL_DIR"
fi
