#!/usr/bin/env bash
# Fixture views and failure injection. Never dump unredacted menu output.
set -Eeuo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
source "$repo/tests/reader-state.sh"
umask 077
root=$(mktemp -d)
export root scenario=normal
trap 'rm -rf "$root"' EXIT
trap 'echo "FAIL connection fixture at line $LINENO" >&2' ERR
cd "$root"
STATE_DIR=$root/state
state_paths
MIHOMO_CONF_DIR=$root/server
MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
MIHOMO_BIN=$root/mihomo
CADDY_CONF=$root/caddy.json
mkdir "$STATE_DIR" "$MIHOMO_CONF_DIR"
out=$root/view
is_root() { :; }
detect_system() { OS_ID=${os:-debian}; }
get_public_ip() { echo 192.0.2.1; }
service_state() { echo active; }
container_state() { echo running; }
container_image_version() { echo version; }
webview_container() { echo webview; }
docker_package() { echo docker-ce; }
docker_current_version() { echo docker-version; }
caddy_current_version() { echo caddy-version; }
mihomo_current_version() { echo mihomo-version; }
reader_version() { echo reader-version; }
cert_exists() { return 0; }
now_time() { echo now; }
time_sync_state() { echo synced; }
congestion_state() { echo bbr; }
systemctl() { echo unexpected >>calls; return 1; }
wget() { echo unexpected >>calls; return 1; }
curl() { echo unexpected >>calls; return 1; }
python3() {
  echo "$3" >>parser
  command python3 -IB "$repo/tests/connection-fixture.py" "${@:3}"
}
view() {
  : >calls
  : >parser
  menu <<<"$1" >"$out" 2>&1
  sed -E 's/\x1B\[[0-9;]*[mK]//g' "$out" >plain
}
redact() {
  sed -E '/^(UUID|公钥|密码|Short ID|SNI|地址（|访问地址)/s/：.*/：[redacted]/' plain
}
check_saved() {
  local field
  while IFS= read -r field; do
    [[ -z $field || $(<"$out") != *"$field"* ]]
  done < <(printf '%s\n' "$SS_PASSWORD" "$PRIVATE_KEY" "$PUBLIC_KEY" "$UUID" "$SHORT_ID" "$VLESS_SNI")
}
view $'\nX\n10\n0\n9'
[[ $(grep -c '请输入正确的数字' plain) == 3 && ! -s calls && ! -s parser ]]
grep -Fq $'\033[31m[1.3.0]\033[0m' "$out"
grep -Fq $'\033[32m0.\033[0m  退出脚本' "$out"
grep -Fq '   当前部署：未安装' plain
head -n 19 plain
menu </dev/null >"$out"
os=ubuntu
view 0
grep -F '更新 Linux 内核' plain
if menu <<<7 >"$out" 2>&1; then exit 1; fi
grep -q '仅支持 Debian' "$out"
os=debian
view 4
grep -Fq "1.  管理 WebView" plain
for choice in 5 6; do
  view "$choice"
  grep -q '请先通过菜单' plain
done
echo 'PASS clean exit, EOF, invalid main input, colors, platform guard and missing state'
warning=$'\033[33m[提示] 配置已变更，请同步。\033[0m'
routing_failed=0
for kind in reader ss combined vless; do
  for port in 443 15443; do
    rm -f "$INFO_FILE" "$MIHOMO_CONF"
    load_info
    if [[ $kind != ss ]]; then
      READER_PUBLIC_PORT=$port READER_VERSION=latest DOMAIN=reader.invalid
      write_caddy_config
    fi
    if [[ $kind == vless ]]; then
      PROXY=vless UUID=$(new_uuid) VLESS_PORT=$port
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
    elif [[ $kind != reader ]]; then
      PROXY=ss SS_PASSWORD=$(new_ss_password) SS_PORT=15555
    fi
    if [[ -n $PROXY ]]; then write_mihomo_config; fi
    save_info
    if has_reader; then
      fixture_reader_state
    else
      rm -f "$COMPOSE_FILE" "$READER_ENV" "$REMOTE_FILE" "$STATE_DIR/reader/"{.remote.env,.reader.env}
    fi
    cp "$INFO_FILE" old
    view 5
    check_saved
    if grep -Eq '密码：|UUID：|访问地址：|端口：|公钥|Short ID|https://reader.invalid' plain; then exit 1; fi
    [[ ! -s calls && ! -s parser ]]
    for label in 时间同步 当前时间 'Linux 内核' 拥塞控制; do grep -q "^$label：" plain; done
    if [[ $kind == reader ]]; then
      if grep -q '^Mihomo：' plain; then exit 1; fi
    else grep -q '^Mihomo：active' plain; fi
    if [[ $kind == ss ]]; then
      if grep -Eq '^(Reader|Caddy|WebView|Docker|SSL 证书)：' plain; then exit 1; fi
    else
      if grep -q '^WebView：' plain; then exit 1; fi
      for label in Reader Caddy Docker 'SSL 证书'; do grep -q "^$label：" plain; done
    fi
    if [[ $port == 443 ]]; then sed -n '/^—————— 查看 Deployment/,$p' plain; fi

    view $'6\n0\n0'
    [[ $(grep -c '一键安装脚本' plain) == 2 && ! -s calls ]]
    if grep -q '配置已变更' plain; then exit 1; fi
    if [[ $kind == reader ]]; then
      view $'6\n1\n0\n0'
      grep -q '请输入正确的数字' plain
      [[ ! -s parser && ! -s calls ]]
      if grep -q '同步最新信息' plain; then exit 1; fi
    else
      grep -Fq $'\033[32m1.\033[0m  同步最新信息' "$out"
      if [[ $kind == vless ]]; then
        [[ $(<plain) == *"$UUID"* && $(<plain) == *"$PUBLIC_KEY"* && $(<plain) != *"$PRIVATE_KEY"* ]]
        grep -Fq 'Short ID：（空）' plain
      else
        [[ $(<plain) == *"$SS_PASSWORD"* ]]
        grep -Fq $'\033[36m192.0.2.1\033[0m' "$out"
      fi
    fi
    if [[ $kind != ss ]]; then
      url=https://reader.invalid
      if [[ $port != 443 ]]; then url+=:$port; fi
      grep -Fxq "访问地址：$url" plain
    fi
    if [[ $kind == ss || $kind == vless ]]; then
      cp plain original
      cp "$MIHOMO_CONF" default
      sed -i '/^rules:/,$d' "$MIHOMO_CONF"
      cat >>"$MIHOMO_CONF" <<'ROUTES'
# user policy
dns: {enable: false}
proxies:
  - {name: local, type: socks5, server: 127.0.0.1, port: 19876}
proxy-groups:
  - {name: policy, type: select, proxies: &choices [local, DIRECT]}
  - {name: other, type: select, proxies: *choices}
proxy-providers:
  backup: {type: file, path: ./backup.yaml}
rule-providers:
  domains: {type: file, behavior: domain, path: ./domains.yaml}
rules:
  - DOMAIN,example.invalid,policy
  - MATCH,REJECT
ROUTES
      sha256sum "$INFO_FILE" "$MIHOMO_CONF" >hashes
      view $'6\n0\n0'
      sha256sum -c --status hashes
      [[ ! -s calls ]]
      if ! cmp -s original plain; then
        echo "FAIL routing-only $kind changed Connection, warning count $(grep -c 配置已变更 plain)"
        routing_failed=1
      else
        echo "PASS routing-only $kind identical view, no service calls, unchanged $(cut -c1-12 hashes | paste -sd / -)"
      fi
      sed -i '/^listeners:/a\  - {name: other, type: http, listen: 127.0.0.1, port: 12801}' "$MIHOMO_CONF"
      connection_data compare
      if [[ $kind == ss ]]; then managed=ss-in; else managed=vless-reality-in; fi
      sed -i "s/name: other, type: http/name: $managed, type: http/" "$MIHOMO_CONF"
      if connection_data compare 2>/dev/null; then exit 1; fi
      sed -i "s/name: $managed/name: missing/g" "$MIHOMO_CONF"
      if connection_data compare 2>/dev/null; then exit 1; fi
      cp default "$MIHOMO_CONF"
      sed -i 's/^    port: /    port: \&shared /' "$MIHOMO_CONF"
      echo 'user-port: *shared' >>"$MIHOMO_CONF"
      cp "$MIHOMO_CONF" alias
      if connection_data compare 2>/dev/null; then exit 1; fi
      if menu <<<$'4\n2\n16666' >"$out" 2>&1; then exit 1; fi
      cmp -s alias "$MIHOMO_CONF"
      echo "PASS $kind second listener allowed, duplicate/missing name and shared scalar rejected"
      cp default "$MIHOMO_CONF"
    fi
    cmp old "$INFO_FILE"
    echo "PASS status and Connection $kind port $port"
    if [[ $port == 443 ]]; then redact | sed -n '/^—————— 查看 Connection/,/^0\.  返回主菜单/p'; fi
    if [[ $kind == vless ]]; then
      sed -i '/^      - uuid:/a\      - uuid: invalid' "$MIHOMO_CONF"
      view $'6\n1'
      grep -q '同步失败' plain
      [[ ! -s calls ]]
    fi
  done
done
[[ $routing_failed == 0 ]]

rm -f "$INFO_FILE"
load_info
PROXY=ss SS_PASSWORD=$(new_ss_password) SS_PORT=15555
READER_PUBLIC_PORT=443 READER_VERSION=latest DOMAIN=reader.invalid
write_mihomo_config
write_caddy_config
save_info
fixture_reader_state
echo '# pending edit' >>"$REMOTE_FILE"
sha256sum "$CADDY_CONF" "$COMPOSE_FILE" "$REMOTE_FILE" >unrelated
cp "$INFO_FILE" old
cp "$MIHOMO_CONF" base
sed -i 's/port: 15555/port:   "15555" # comment/' "$MIHOMO_CONF"
cp "$MIHOMO_CONF" formatted
view 6
if grep -q '配置已变更' plain; then exit 1; fi
[[ ! -s calls ]]
cmp formatted "$MIHOMO_CONF"
cmp old "$INFO_FILE"
echo 'PASS formatting, quotes, EOF in Connection and read-only view'
# Change the password without supplying it to any external command.
SS_PASSWORD=$(new_ss_password)
write_mihomo_config
grep -q '# comment' "$MIHOMO_CONF"
cp "$MIHOMO_CONF" pending
load_info
warning_check() {
  view 6
  grep -Fxq "$warning" "$out"
  [[ $(<plain) == *"$SS_PASSWORD"* && ! -s calls ]]
}
warning_check
if menu <<<$'4\n2\n16666' >"$out" 2>&1; then exit 1; fi
cmp -s old "$INFO_FILE"
cmp -s pending "$MIHOMO_CONF"
[[ ! -s calls ]]
echo 'PASS management refuses pending edits before service changes'
# Directly compare both streams, including colors and the absence of diagnostics.
attempt() {
  local result=$1 color=$Red
  if [[ $result == 成功 ]]; then color=$Green; fi
  printf '正在同步最新信息……\n%b同步%s%b\n' "$color" "$result" "$Font" >expected
  : >calls
  if sync_connection >actual 2>errors; then
    [[ $result == 成功 ]]
  else
    [[ $result == 失败 ]]
  fi
  cmp -s actual expected
  [[ ! -s errors ]]
  sha256sum -c --status unrelated
}
for scenario in missing malformed duplicate ambiguous unsafe unsupported unreadable stopped bad-check \
                validate-edit reload-error other-owner missing-tcp concurrent record-edit save readback; do
  cp old "$INFO_FILE"
  cp pending "$MIHOMO_CONF"
  case $scenario in
    missing) rm "$MIHOMO_CONF" ;;
    malformed) echo 'invalid: [' >>"$MIHOMO_CONF" ;;
    duplicate) sed -i '/^    port:/a\    port: 15556' "$MIHOMO_CONF" ;;
    ambiguous) sed -i '/^rules:/i\  - {name: second, type: shadowsocks}' "$MIHOMO_CONF" ;;
    unsafe) echo 'x: !!python/object/apply:os.system ["touch should-not-exist"]' >>"$MIHOMO_CONF" ;;
    unsupported) sed -i 's/15555/443/' "$MIHOMO_CONF" ;;
    unreadable) rm "$MIHOMO_CONF"; ln -s "$root/pending" "$MIHOMO_CONF" ;;
  esac
  warning_check
  if [[ -e $MIHOMO_CONF ]]; then cp "$MIHOMO_CONF" user-file; fi
  cp old expected-record
  case $scenario in
    validate-edit|concurrent) echo '# concurrent edit' >>user-file ;;
    record-edit) echo 'SHORT_ID=' >>expected-record ;;
  esac
  echo "Checking $scenario"
  attempt 失败
  [[ ! -e should-not-exist ]]
  cmp -s expected-record "$INFO_FILE"
  [[ $(stat -c %a "$INFO_FILE") == 600 ]]
  case $scenario in
    missing) [[ ! -e $MIHOMO_CONF ]] ;;
    unreadable) rm "$MIHOMO_CONF" ;;
    *) cmp -s user-file "$MIHOMO_CONF" ;;
  esac
  case $scenario in
    missing|malformed|duplicate|ambiguous|unsafe|unsupported|unreadable) [[ ! -s calls ]] ;;
    stopped|bad-check|validate-edit) if grep -q reload calls; then exit 1; fi ;;
    *) [[ $(grep -cx reload calls) == 1 ]] ;;
  esac
  echo "PASS $scenario, prior data protected, two lines, calls $(sort -u calls | paste -sd ',' -)"
done
cp old "$INFO_FILE"
cp base "$MIHOMO_CONF"
scenario=delay
# Replace the YAML between display and selection, without closing the menu.
(
  read() {
    builtin read "$@" || return 1
    if [[ ${!#} == selection && $selection == 1 && ! -e swapped ]]; then
      cp pending "$MIHOMO_CONF"
      touch swapped
    fi
    return 0
  }
  view $'6\nbad\n1\n0\n0'
)
grep -q '同步成功' plain
[[ $(grep -cx -- '-t' calls) == 4 ]]
if grep -q '配置已变更' plain; then exit 1; fi
load_info
view 6
[[ $(<plain) == *"$SS_PASSWORD"* && $READER_PUBLIC_PORT == 443 ]]
if grep -q '配置已变更' plain; then exit 1; fi
cmp pending "$MIHOMO_CONF"
echo 'PASS reread on selection, invalid input retry, delayed TCP listener, refresh and reopen'
cp base "$MIHOMO_CONF"
scenario=reload-error
view $'6\n1\n0\n0'
[[ $(grep -c '配置已变更' plain) == 2 ]]
grep -q '同步失败' plain
scenario=normal
attempt 成功
connection_data compare
echo 'PASS same-port reload error retains warning, retry succeeds, both streams exact, unrelated files unchanged'
