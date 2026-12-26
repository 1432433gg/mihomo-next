#!/usr/bin/env bash
# Exact menu-level JSON span and recovery checks, on disposable paths.
set -Eeuo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
source "$repo/tests/reader-state.sh"
umask 077
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
trap 'echo "FAIL port fixture at $LINENO" >&2' ERR
cd "$root"
STATE_DIR=$root/state
mkdir "$STATE_DIR"
state_paths
CADDY_CONF=$root/caddy.json
MIHOMO_CONF_DIR=$root/server
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
is_root() { :; }
detect_system() { OS_ID=debian; }
port_in_use() { return 1; }
sleep() { :; }
if [[ ${VALIDATE_LIVE_TOOLS:-} == 1 ]]; then
  MIHOMO_BIN=$(command -v mihomo)
  CADDY_BIN=$(command -v caddy)
  CADDY_XDG=$root/caddy-data
  echo 'Validating staged YAML and JSON with real Mihomo and Caddy'
else
  check_mihomo_config() { :; }
fi
check_caddy_config() {
  if [[ ${VALIDATE_LIVE_TOOLS:-} == 1 ]]; then
    XDG_DATA_HOME=$CADDY_XDG XDG_CONFIG_HOME=$CADDY_XDG "$CADDY_BIN" validate --config "$CADDY_CONF" >/dev/null 2>&1 || return 1
  fi
  if [[ $CADDY_CONF != "$root/caddy.json" ]]; then
    echo validate-proposal >>trace
    cmp -s expected "$CADDY_CONF" || return 1
    if [[ $case_name == race ]]; then echo ' ' >>"$root/caddy.json"; fi
    [[ $case_name != reject ]]
  else
    echo validate-installed >>trace
  fi
}
systemctl() {
  echo "$*" >>trace
  if [[ $1 == is-enabled ]]; then echo enabled; fi
  [[ $case_name != rollback || $* != "restart caddy" ]]
}
failed=0
for kind in reader vless; do
  for case_name in control equal redirect reject race rollback; do
    rm -f "$INFO_FILE" "$MIHOMO_CONF"
    load_info
    DOMAIN=example.invalid READER_PUBLIC_PORT=443 READER_VERSION=latest
    item=1
    if [[ $kind == vless ]]; then
      PROXY=vless VLESS_PORT=443 UUID=$(new_uuid) item=2
      read -r PRIVATE_KEY PUBLIC_KEY < <(python3 -IB - <<'PY'
import base64
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, PublicFormat, NoEncryption
k = X25519PrivateKey.generate()
def enc(v):
    return base64.urlsafe_b64encode(v).decode().rstrip("=")
print(enc(k.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())), enc(k.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)))
PY
)
      write_mihomo_config
      cp "$MIHOMO_CONF" yaml-before
    fi
    write_caddy_config
    fixture_reader_state
    save_info
    cp "$INFO_FILE" saved
    value=:443
    if [[ $case_name == control ]]; then value=:444; fi
    if [[ $case_name == redirect ]]; then value='https://{http.request.host}{http.request.uri}'; fi
    sed -i '/"Strict-Transport-Security"/i\                    "X-Reference": ["'"$value"'"],' "$CADDY_CONF"
    cp "$CADDY_CONF" before
    sed -e '/"Location":/s/host}{/host}:15443{/' -e '/"listen":/s/":443"/":15443"/' before >expected
    : >trace
    if menu <<<"4"$'\n'"$item"$'\n15443' >view 2>errors; then outcome=success; else outcome=failure; fi
    echo "$kind $case_name $outcome calls $(paste -sd , trace)"
    if [[ $case_name == control || $case_name == equal || $case_name == redirect ]]; then
      if [[ $outcome != success ]]; then echo "FAIL $kind $case_name"; failed=1; continue; fi
      cmp expected "$CADDY_CONF"
      grep -Fxq 'READER_PUBLIC_PORT=15443' "$INFO_FILE"
      if [[ $kind == vless ]]; then
        grep -Fxq 'VLESS_PORT=15443' "$INFO_FILE"
        sed 's/port: 443$/port: 15443/' yaml-before | cmp -s - "$MIHOMO_CONF"
      fi
      diff -U0 before "$CADDY_CONF" | grep -E '^[+-] +' || :
      grep -F 'X-Reference' "$CADDY_CONF"
      if ! grep -q validate-proposal trace; then failed=1; fi
    else
      [[ $outcome == failure ]]
      if [[ $case_name == race ]]; then echo ' ' >>before; fi
      cmp before "$CADDY_CONF"
      cmp -s saved "$INFO_FILE"
      if [[ $kind == vless ]]; then cmp -s yaml-before "$MIHOMO_CONF"; fi
      if [[ $case_name == rollback ]]; then
        grep -qx 'start caddy' trace
        if [[ $kind == vless ]]; then grep -qx 'start mihomo' trace; fi
        grep -q 已恢复 view
      elif grep -Eq '^(start|stop|restart|enable|disable|daemon-reload)' trace; then
        echo "FAIL preflight cycled a service"
        failed=1
      fi
    fi
  done
done
[[ $failed == 0 ]]
echo "PASS Reader and shared VLESS exact spans, refusal, concurrent edit and partial rollback"
