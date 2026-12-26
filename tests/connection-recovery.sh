#!/usr/bin/env bash
# Exercise the actual menus with a synthetic service and a one-shot save error.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
source "$repo/tests/reader-state.sh"
umask 077
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export root scenario=normal
cd "$root"
STATE_DIR=$root/state
state_paths
MIHOMO_CONF_DIR=$root/server
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
CADDY_CONF=$root/caddy.json
mkdir -p "$STATE_DIR/reader" "$MIHOMO_CONF_DIR"
fixture_reader_state
echo volume >"$COMPOSE_FILE"
echo settings >"$READER_ENV"
is_root() { :; }
detect_system() { OS_ID=debian; }
get_public_ip() { echo 192.0.2.1; }
systemctl() {
  echo "$*" >>services
  if [[ $1 == is-enabled ]]; then echo enabled; fi
  return 0
}
check_mihomo_config() { [[ $# -gt 0 || ! -e reject-after-write ]]; }
sleep() { :; }
python3() {
  if [[ $3 == sync && -e injected ]]; then
    cmp -s before "$INFO_FILE" || return 1
    if [[ $scenario == reload-once ]]; then cmp -s edited "$MIHOMO_CONF" || return 1; fi
    echo preserved >>calls
  fi
  command python3 -IB "$repo/tests/connection-fixture.py" "${@:3}"
}
launch() {
  menu <<<"$1" >view 2>errors
}
reset_state() {
  rm -f "$INFO_FILE" "$MIHOMO_CONF" applied vless injected
  : >calls
  : >services
  load_info
  DOMAIN=example.invalid READER_VERSION=latest READER_PUBLIC_PORT=443
  PROXY=$1
  if [[ $PROXY == ss ]]; then
    SS_PORT=16666
    SS_PASSWORD=$(new_ss_password)
  else
    touch vless
    VLESS_PORT=16666 READER_PUBLIC_PORT=16666
    UUID=$(new_uuid)
    read -r PRIVATE_KEY PUBLIC_KEY < <(command python3 -IB - <<'PY'
import base64
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, PublicFormat, NoEncryption
k = X25519PrivateKey.generate()
def enc(v):
    return base64.urlsafe_b64encode(v).decode().rstrip("=")
print(enc(k.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())), enc(k.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)))
PY
)
  fi
  write_mihomo_config
  write_caddy_config
  save_info
  cp "$INFO_FILE" before
}
edit_credential() {
  if [[ $PROXY == ss ]]; then
    sed -i "s|password: .*|password: \"$(new_ss_password)\"|" "$MIHOMO_CONF"
  else
    sed -i "s/uuid: .*/uuid: $(new_uuid)/" "$MIHOMO_CONF"
  fi
}
# Keep both protocols on their original port for the injected failures.
export fixture_port=16666
# Check each refresh separately. The retry must see the unmodified files.
display_failed=0
for kind in ss vless; do
  for edit in unchanged routing credential; do
    reset_state "$kind"
    changed=0
    case $edit in
      routing) sed -i 's/MATCH,DIRECT/MATCH,REJECT/' "$MIHOMO_CONF" ;;
      credential) changed=1; edit_credential ;;
    esac
    cp "$MIHOMO_CONF" edited
    scenario=reload-once
    launch $'6\n1\n1\n0\n0'
    [[ ! -s errors && ! -s services && $(stat -c %a "$INFO_FILE") == 600 ]]
    [[ $(grep -cx validate calls) == 2 && $(grep -cx reload calls) == 2 ]]
    grep -qx preserved calls
    cmp -s edited "$MIHOMO_CONF"
    connection_data compare
    printf '正在同步最新信息……\n%b同步失败%b\n正在同步最新信息……\n%b同步成功%b\n' \
      "$Red" "$Font" "$Green" "$Font" >expected
    grep -A1 -x '正在同步最新信息……' --no-group-separator view | cmp -s expected -
    echo "AC-06 $kind $edit, failed reload then retry, files preserved, stderr empty"
    if ! awk -v changed="$changed" '
      /^—————— 查看 Connection / {page++}
      /配置已变更/ {warnings[page]++}
      /^以下为上次保存的信息$/ {labels[page]++; if (details[page]) bad=1}
      /^—————— (Shadowsocks 2022|VLESS Reality) / {details[page]++}
      /^(密码|UUID)：/ {credential[page]=$0}
      END {
        if (!credential[1] || credential[1]!=credential[2] || !credential[3]) bad=1
        if ((credential[1]!=credential[3]) != changed) bad=1
        for (i=1; i<=3; i++) {
          printf "  %s warning=%d saved-label=%d\n", (i==1?"initial":i==2?"failed":"retry"), warnings[i], labels[i]
          if (warnings[i]+0 != (i<3 && changed) || labels[i]+0 != (i==2 || (i==1 && changed)) || details[i]!=1) bad=1
        }
        exit (bad || page!=3)
      }' view; then
      echo "FAIL AC-06 $kind $edit display"
      display_failed=1
    fi
    # Leave after another failure. Reopening in the same process must be clean.
    rm -f injected
    scenario=reload-error
    launch $'6\n1\n0\n6\n0\n0'
    [[ ! -s errors && $(grep -c '查看 Connection —' view) == 3 ]]
    grep -q 同步失败 view
    awk '/^—————— 查看 Connection / {page++} page==3 && /上次保存|配置已变更/ {exit 1}' view
    echo "  reopened after failure, no label or warning"
  done
done
(( display_failed == 0 )) || exit 1
for kind in ss vless; do
  reset_state "$kind"
  cp "$MIHOMO_CONF" valid
  for scenario in malformed ambiguous stopped bad-check reload-error reload-timeout \
                  changed-pid missing-tcp wrong-udp other-owner concurrent; do
    cp valid "$MIHOMO_CONF"
    : >calls
    edit_credential
    case $scenario in
      malformed) echo 'invalid: [' >>"$MIHOMO_CONF" ;;
      ambiguous) sed -i "/^rules:/i\\  - {name: $(awk '/^  - name:/ {print $3}' "$MIHOMO_CONF"), port: 18888}" "$MIHOMO_CONF" ;;
    esac
    cp "$MIHOMO_CONF" expected
    if [[ $scenario == concurrent ]]; then echo '# concurrent edit' >>expected; fi
    launch $'6\n1\n0\n0'
    [[ ! -s errors && ! -s services && $(stat -c %a "$INFO_FILE") == 600 ]]
    grep -Fxq "$(printf '%b同步失败%b' "$Red" "$Font")" view
    [[ $(grep -c 上次保存 view) == 2 ]]
    cmp -s expected "$MIHOMO_CONF"
    cmp -s before "$INFO_FILE"
    case $scenario in
      malformed|ambiguous) [[ ! -s calls ]] ;;
      stopped) [[ $(<calls) == is-active ]] ;;
      bad-check) [[ $(tail -1 calls) == validate ]] ;;
      reload-error|reload-timeout) [[ $(tail -1 calls) == reload ]] ;;
      changed-pid) [[ $(grep -cx -- '-t' calls) == 1 && $(tail -1 calls) == show ]] ;;
      wrong-udp) [[ $(grep -cx -- '-u' calls) == 12 ]] ;;
      other-owner|missing-tcp) [[ $(grep -cx -- '-t' calls) == 12 ]] ;;
      concurrent) grep -qx -- '-u' calls ;;
    esac
    echo "PASS simulated $kind $scenario, saved 0600, calls $(sort calls | uniq -c | xargs)"
    sha256sum "$INFO_FILE" "$MIHOMO_CONF"
  done
done
failed=0
for kind in ss vless; do
  reset_state "$kind"
  scenario=port-retry
  sed -i 's/port: 16666/port: 17777/' "$MIHOMO_CONF"
  if [[ $kind == vless ]]; then sed -i 's/:16666{/:17777{/' "$CADDY_CONF"; fi
  sha256sum "$MIHOMO_CONF" "$CADDY_CONF" "$COMPOSE_FILE" "$READER_ENV" >protected
  launch $'6\n1\n1\n0\n0'
  sha256sum -c --status protected
  [[ ! -s services && ! -s errors && -e injected ]]
  grep -qx preserved calls
  echo "R1 $kind 6/1/1 trace $(paste -sd ',' calls)"
  echo "warnings $(grep -c '配置已变更' view) failures $(grep -c '同步失败' view) successes $(grep -c '同步成功' view)"
  if ! grep -q '同步成功' view; then
    cmp -s before "$INFO_FILE"
    echo "FAIL R1 $kind saved port still stale"
    failed=1
    continue
  fi
  [[ $(grep -c '配置已变更' view) == 2 && $(grep -c '同步失败' view) == 1 ]]
  [[ $(grep -c '同步成功' view) == 1 && $(grep -cx reload calls) == 2 ]]
  [[ $(stat -c %a "$INFO_FILE") == 600 ]]
  load_info
  if [[ $kind == ss ]]; then
    [[ $SS_PORT == 17777 && $READER_PUBLIC_PORT == 443 ]]
  else
    [[ $VLESS_PORT == 17777 && $READER_PUBLIC_PORT == 17777 ]]
  fi
  [[ $DOMAIN == example.invalid && $READER_VERSION == latest ]]
  launch $'6\n0\n0'
  if grep -q '配置已变更' view; then exit 1; fi
  echo "PASS R1 $kind retry, 0600, unchanged YAML/Caddy/Reader, clean reopen"
done
for form in quoted '|-' '>-'; do
  reset_state ss
  scenario=normal
  if [[ $form != quoted ]]; then
    sed -i -E "s/^(    password: )\"([^\"]+)\"/\\1$form # keep header\\n      \\2/" "$MIHOMO_CONF"
  fi
  cp "$MIHOMO_CONF" original
  connection_data compare
  previous=$SS_PASSWORD
  if ! launch $'4\n1\n'; then
    cmp -s original "$MIHOMO_CONF"
    cmp -s before "$INFO_FILE"
    echo "FAIL R2 $form $(paste -sd ',' services)"
    failed=1
    continue
  fi
  load_info
  [[ $SS_PASSWORD != "$previous" && $SS_UDP == true ]]
  grep -Fxq '    udp: true' "$MIHOMO_CONF"
  if [[ $form != quoted ]]; then grep -Fq '# keep header' "$MIHOMO_CONF"; fi
  connection_data compare
  launch $'6\n0\n0'
  if grep -q '配置已变更' view; then exit 1; fi
  echo "PASS R2 $form password rotated, UDP retained, clean reopen"
done

reset_state ss
cp "$MIHOMO_CONF" original
# A proposal with an invalid generated scalar must fail before the write.
if ( new_ss_password() { echo invalid; }; launch $'4\n1\n' ); then exit 1; fi
cmp -s original "$MIHOMO_CONF"
cmp -s before "$INFO_FILE"
if grep -Eq '^(stop|start|restart|enable|disable|daemon-reload)( |$)' services; then
  echo "FAIL R2 rejected patch cycled service $(paste -sd ',' services)"
  failed=1
else
  echo "PASS R2 pre-write rejection, unchanged files, no service mutation"
fi
touch reject-after-write
: >services
if launch $'4\n1\n'; then exit 1; fi
cmp -s original "$MIHOMO_CONF"
cmp -s before "$INFO_FILE"
grep -Fxq 'stop mihomo' services
grep -Fxq 'start mihomo' services
echo 'PASS R2 partial change still restores config and service'
for scenario in port-foreign port-unknown port-ambiguous port-no-tcp port-no-udp; do
  reset_state ss
  touch applied
  sed -i 's/port: 16666/port: 17777/' "$MIHOMO_CONF"
  launch $'6\n1\n0\n0'
  grep -q '同步失败' view
  cmp -s before "$INFO_FILE"
  [[ ! -s services ]]
  if grep -qx reload calls; then exit 1; fi
  echo "PASS R1 rejected $scenario"
done
exit "$failed"
