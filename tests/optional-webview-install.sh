#!/usr/bin/env bash
# Set COMPOSE_V1 and COMPOSE_V2 to validator executable paths to run real config checks.
set -euo pipefail
set -E
trap 'echo "FAIL fixture ${BASH_SOURCE[0]}:$LINENO ($entry $name)" >&2' ERR
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export COMPOSE_ANSI=never

fail() { grep -E '错误|FAIL|unbound variable|No such file|line [0-9]+' "$root/output" >&2 || :; echo "FAIL $entry $name: $*" >&2;  exit 1; }
has() { grep -Fq -- "$1" "$2"; }
reset() {
  name=$1
  local host=$root/$entry-$name/etc
  # Docker metadata must not create an installer record after a failed start.
  engine=${host%/*}/docker
  mkdir -p "$host" "$engine"
  STATE_DIR=$host/mihomo-next
  state_paths
  MIHOMO_CONF_DIR=$host/mihomo
  MIHOMO_CONF=$MIHOMO_CONF_DIR/config.yaml
  MIHOMO_SERVICE=$host/systemd/system/mihomo.service
  MIHOMO_BIN=$host/mihomo-bin
  CADDY_CONF_DIR=$host/caddy
  CADDY_CONF=$CADDY_CONF_DIR/caddy.json
  CADDY_SERVICE=$host/systemd/system/caddy.service
  CADDY_BIN=$host/caddy-bin
  CADDY_DATA=$host/certificates
  calls=$root/calls
  downloads=$root/downloads
  fixture_os=debian
  missing=""
  busy=""
  : >"$calls"
  : >"$downloads"
  : >"$root/output"
}

is_root() { :; }
detect_system() { OS_ID=$fixture_os; OS_CODENAME=bookworm; }
install_deps() { echo install-deps >>"$calls"; }
domain_check() { [[ $DOMAIN == example.invalid ]]; }
configure_chrony() { echo sync >>"$calls"; configure_chrony_file "$root/chrony"; }
disable_firewall() { echo firewall >>"$calls"; }
install_docker() { echo docker-install >>"$calls"; engine_missing=0; }
install_mihomo() { echo "install-mihomo $*" >>"$calls"; }
install_caddy() { echo "install-caddy $*" >>"$calls"; }
check_caddy_config() { [[ ! -f $root/fail-caddy ]]; }
check_mihomo_config() { :; }
systemctl() { echo "$*" >>"$calls"; }
port_in_use() { [[ $1 == "$busy" ]]; }
get_public_ip() { echo 192.0.2.10; }
new_ss_password() { echo AAECAwQFBgcICQoLDA0ODw==; }
new_uuid() { echo 11111111-1111-4111-8111-111111111111; }
generate_keys() {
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
}
wait_for_cert() { :; }
flock() { [[ "$*" == '-x 9' ]]; }
sleep() { :; }
service_state() { echo running; }
mihomo_current_version() { echo fixture; }
caddy_current_version() { echo fixture; }
docker_current_version() { echo fixture; }
docker_package() { echo docker-ce; }
time_sync_state() { echo fixture; }
now_time() { echo fixture; }
cert_exists() { return 1; }
congestion_state() { echo fixture; }
github_latest_tag() { echo "latest $1" >>"$calls"; echo "${fixture_latest:-v2.0.0}"; }

image_id() {
  if [[ -f $engine/${1##*:}.tag ]]; then
    cat "$engine/${1##*:}.tag"
  else
    printf 'sha256:%s-%s\n' "${1##*/}" default
  fi
}

docker() {
  case "$1" in
    compose) shift; [[ $entry == plugin ]] && mock_compose "$@" ;;
    pull)
      echo "pull $2" >>"$calls"
      [[ $2 != *:missing && $2 != *:2.9.9-* && $2 != *:1.9.9 ]] && echo "sha256:${2##*/}-${fixture_digest:-default}" >"$engine/${2##*:}.tag"
      ;;
    image)
      if [[ $2 == tag ]]; then
        echo "$3" >"$engine/${4##*:}.tag"
      elif [[ $4 == '{{.Id}}' ]]; then
        image_id "$5"
      else
        local tag=${5##*:}
        case "$4" in
          *image.title*)
            case $5 in
              *webview-next*) echo webview-next ;;
              *reader-next:1.2.*) echo '<no value>' ;;
              *) echo reader-next ;;
            esac ;;
          *image.version*)
            if [[ $tag == latest-* ]]; then echo 1.3.0; else echo "${tag%%-*}"; fi ;;
          *edition*) tag=${tag#*-}; echo "${wrong_edition:-${tag%%-*}}" ;;
        esac
      fi
      ;;
    info) [[ ${engine_missing:-0} == 0 ]] || return 1; echo '["name=seccomp,profile=builtin"]' ;;
    network) echo 1 ;;
    ps)
      if [[ -n ${orphan_project:-} && $* == *"project=$orphan_project-next"* ]]; then
        echo "$orphan_project-next $orphan_project"
        return 0
      fi
      case "$*" in
        *project=reader-next*) if [[ -f $STATE_DIR/reader.container ]]; then echo 'reader-next reader'; fi ;;
        *project=webview-next*) if [[ -f $STATE_DIR/webview.container ]]; then echo 'webview-next webview'; fi ;;
      esac
      ;;
    inspect)
      if [[ -n ${orphan_name:-} && $2 == "$orphan_name-next" ]]; then return 0; fi
      local format="" service ref id running health generation
      if [[ $2 == -f ]]; then format=$3; shift 2; fi
      case "$2" in
        reader-next|reader-id) service=reader ;;
        webview-next|webview-id) service=webview ;;
        *) return 1 ;;
      esac
      [[ -f $STATE_DIR/$service.container ]] || return 1
      read -r ref id running health generation <"$STATE_DIR/$service.container"
      case "$format" in
        *project.working_dir*) echo "$STATE_DIR/$service" ;;
        *com.docker.compose.project*) echo reader-next ;;
        *State.Health*)
          if [[ -f $STATE_DIR/check-first-attach-readiness ]]; then
            [[ ! -e $VERSION_FILE ]] || return 1
            printf 'readiness %s %s\n' "$service" "$health" >>"$calls"
          fi
          echo "$health"
          ;;
        *Image*State.Running*) echo "$ref $id $running" ;;
        '{{.Config.Image}} {{.Image}}') echo "$ref $id" ;;
        '{{.Config.Image}}') echo "$ref" ;;
        '{{.Image}}') echo "$id" ;;
        '{{.State.Running}}') echo "$running" ;;
        '{{.State.Status}}')
          if [[ $running == true ]]; then echo running; else echo "$health"; fi
          ;;
        '') : ;;
        *) return 1 ;;
      esac
      ;;
    *) return 1 ;;
  esac
}

docker-compose() { mock_compose "$@"; }
mock_compose() {
  if [[ $1 == version ]]; then return 0; fi
  [[ $1 == -p && $2 =~ ^(reader|webview)-next$ && $3 == -f ]] || return 1
  local project=$2 file=$4 service ref id old_running health running generation=0 cli_path=$4
  shift 4
  service=${!#}
  case "$1" in
    config)
      if [[ -f $root/invalid-config ]]; then return 1; fi
      if [[ -n $validator ]]; then
        if command -v cygpath >/dev/null; then cli_path=$(cygpath -aw "$file"); fi
        "$validator" -p "$project" -f "$cli_path" "$@" 2>>"$calls"
      else
        has "  ${project%-next}:" "$file"
      fi
      ;;
    up)
      echo "compose $*" >>"$calls"
      [[ $* == "up -d --no-deps --force-recreate $service" || $* == "up -d --no-deps $service" || $* == "up --no-start --no-deps --force-recreate $service" ]] || return 1
      [[ $service == reader || $service == webview ]] || return 1
      ref=$(awk -v service="$service" '
        /^  [^ ]/ { selected = ($1 == service ":") }
        selected && /^    image:/ { print $2; exit }
      ' "$file")
      [[ -n $ref ]] || return 1
      id=$(image_id "$ref")
      running=true
      if [[ -f $STATE_DIR/$service.container ]]; then
        read -r _ _ old_running _ generation <"$STATE_DIR/$service.container"
        if [[ $* == *--no-start* ]]; then running=false; fi
      elif [[ $* == *--no-start* ]]; then
        running=false
      fi
      health=running
      if [[ $service == webview ]]; then health=healthy; fi
      if [[ $running == false ]]; then health=exited; fi
      if [[ -f $engine/$service.count ]]; then generation=$(<"$engine/$service.count"); fi
      ((generation+=1))
      echo "$generation" >"$engine/$service.count"
      if [[ ${fail_first:-} == "$service" ]]; then
        printf '%s %s false created %s\n' "$ref" "$id" "$generation" >"$STATE_DIR/$service.container"
        return 1
      fi
      if [[ -f $STATE_DIR/fail-$service ]]; then
        read -r health_failure <"$STATE_DIR/fail-$service"
        rm "$STATE_DIR/fail-$service"
        if [[ $health_failure == startup ]]; then
          printf '%s %s false created %s\n' "$ref" "$id" "$generation" >"$STATE_DIR/$service.container"
          return 1
        fi
        health=unhealthy
      fi
      printf '%s %s %s %s %s\n' "$ref" "$id" "$running" "$health" "$generation" >"$STATE_DIR/$service.container"
      ;;
    ps)
      if [[ -f $STATE_DIR/$service.container ]]; then echo "$service-id"; fi
      ;;
    stop)
      echo "compose $*" >>"$calls"
      if [[ -f $root/fail-stop ]]; then return 1; fi
      sed -i -E 's/ (true|false) [^ ]* / false exited /' "$STATE_DIR/$service.container"
      ;;
    rm)
      echo "compose $*" >>"$calls"
      [[ $* == "rm -f -s $service" ]] && rm -f "$STATE_DIR/$service.container"
      ;;
    *) return 1 ;;
  esac
}



# The live test runs the actual Docker environment readback.
reader_pair_matches() { [[ ! -e $root/readback-error ]]; }
probe_request() {
  local edition
  if [[ $1 == "$LOCAL_URL" ]]; then
    echo probe-local >>"$calls"
    has ' true healthy ' "$STATE_DIR/webview.container" || return 1
    [[ $2 == "$(pair_data token "$WEBVIEW_DIR/.token.env")" ]] || return 1
    edition=$(awk '{print $1}' "$STATE_DIR/webview.container")
    edition=${edition##*-}
  else
    echo probe-remote >>"$calls"
    [[ $1 == http://remote.invalid:8050 && $2 == "$remote_secret" && ${offline:-0} == 0 ]] || return 1
    edition=full
  fi
  if [[ ${reply:-} ]]; then printf '%s\n%s' "$reply" "${code:-200}"
  else printf '{"version":2,"timeout_ms":4000,"edition":"%s"}\n%s' "$edition" "${code:-200}"; fi
}

record_files() {
  local dir=${STATE_DIR%/*}
  [[ $(uname -s) == Linux ]] || return 0
  echo "=== files $name ==="
  (cd "$dir" && find . -mindepth 1 ! -name '*.tag' ! -name '*.container' -exec stat -c '%a %n' {} + | sort)
  [[ $(stat -c %a "$STATE_DIR") == 700 && $(stat -c %a "$INFO_FILE") == 600 ]]
  if [[ -d $dir/systemd/system ]]; then
    [[ -z $(find "$dir/systemd/system" -mindepth 1 -type d -print -quit) ]]
  fi
}

trace_action() {
  local input=$1
  echo "=== $name action ${input:0:1} ==="
  sed 's/^/call /' "$calls"
  printf 'downloads:'
  sort "$downloads" | xargs -r printf ' %s'
  echo
}

# Compare only generated files. All credentials here are deterministic fixtures.
config_snapshot() {
  local file
  for file in "$MIHOMO_CONF" "$CADDY_CONF" "$COMPOSE_FILE" "$READER_ENV"; do
    if [[ -f $file ]]; then
      echo "[$(basename "$file")]"
      cat "$file"
    fi
  done
}

run_ok() {
  : >"$calls"
  : >"$downloads"
  if [[ $entry == menu && $1 == 4* ]]; then config_snapshot >"$root/pre"; fi
  menu <<<"$1" >"$root/output" 2>&1 || fail "menu ${1:0:1}"
  trace_action "$1"
  if [[ $entry == menu && $1 == 4* ]]; then
    config_snapshot >"$root/post"
    if ! cmp -s "$root/pre" "$root/post"; then echo "configuration changed"; fi
  fi
  case ${1:0:1} in
    1|2|3) record_files ;;
  esac
}
run_fail() {
  : >"$calls"
  : >"$downloads"
  if menu <<<"$1" >"$root/output" 2>&1; then fail "accepted ${1:0:1}"; fi
}
requests() {
  printf '%s: ' "$name"
  sort "$downloads" | paste -sd ' ' -
  diff -u <(printf '%s\n' "$@" | sed '/^$/d' | sort) <(sort "$downloads") || fail 'template set or multiplicity'
}
wget() {
  [[ $4 == -O && $6 == "$REPO_RAW/"* ]] || return 1
  local path=${6#"$REPO_RAW/"}
  echo "$path" >>"$downloads"
  [[ $path != "${missing:-}" ]] && cp "$repo/$path" "$5"
}
: >"$root/chrony"

python3 -IB "$repo/tests/webview-transport.py"
entry=menu
validator=""
SCRIPT_DIR=$root/no-local-templates
capture() {
  echo "=== $name $1 ==="
  sed -E 's/\x1B\[[0-9;]*[mK]//g' "$root/output"
}
fingerprint() {
  (cd "$STATE_DIR/.." && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
}
unchanged() {
  local before after
  before=$(fingerprint)
  run_fail "$1"
  after=$(fingerprint)
  [[ $before == "$after" && ! -s $calls && ! -s $downloads ]] || fail "mutation on refusal $1"
  tail -n 1 "$root/output"
  echo "refused $name $1 before=$before after=$after"
}
check_management() {
  local row i=0
  for row in "$@"; do
    ((i+=1))
    printf '%d.  %s\n' "$i" "$row"
  done >"$root/expected-menu"
  echo '0.  返回主菜单' >>"$root/expected-menu"
  sed -E 's/\x1B\[[0-9;]*[mK]//g' "$root/output" |
    sed -n '/^—————— 管理 Deployment ——————$/,/^0\.  返回主菜单$/{ /^——————/!p; }' >"$root/actual-menu"
  diff -u "$root/expected-menu" "$root/actual-menu" || fail management
}
mihomo_item='更新 Mihomo'
cert_item='重新申请 SSL 证书'
reader_items=('更新 Caddy' '更新 Docker' '更新 Reader' '管理 WebView')
ss_items=('修改 SS 密码' '修改 SS 端口（当前 15000）')
reset fresh
run_ok 4
check_management '管理 WebView'
run_ok $'4\n1\n0\n0'
has '1.' "$root/output"
has '安装 WebView Lite' "$root/output"
has '安装 WebView Full' "$root/output"
for page in 3 4; do
  run_fail $'4\n1\n'"$page"
  has '请先安装' "$root/output"
done
run_ok 4
capture fresh
fixture_os=ubuntu
run_ok 5
has '更新 Linux 内核' "$root/output"
capture ubuntu
run_ok $'\ninvalid\n10\n0'
has '请输入正确的数字' "$root/output"
[[ $(grep -c '一键安装脚本' "$root/output") == 4 ]]
[[ ! -s $calls && ! -s $downloads ]]
reset legacy
mkdir -p "$STATE_DIR"
echo 'MODE=reality' >"$STATE_DIR/info.conf"
for choice in 1 2 3 4 5 6; do
  unchanged "$choice"
  has '仅支持安装脚本 1.3.0 起创建的部署' "$root/output"
done
capture legacy

common=system/chrony-google.conf
reader=(reader/reader.env reader/webview.env reader/docker-compose.yaml caddy/caddy.service caddy/caddy.json)
ss=(mihomo/shadowsocks-2022.yaml mihomo/mihomo.service)
vless=(mihomo/vless-reality.yaml mihomo/mihomo.service)
for name in vless ss reader; do
  reset "$name"
  case $name in
    vless) choice=1; label='VLESS Reality'
      run_ok $'1\nexample.invalid\n443'
      requests "$common" "${vless[@]}" "${reader[@]}"
      has '127.0.0.1:8443' "$CADDY_CONF"
      unchanged 2; unchanged 3 ;;
    ss) choice=2; label='Shadowsocks 2022'
      run_ok $'2\n15000'
      requests "$common" "${ss[@]}"
      [[ ! -e $CADDY_CONF && ! -e $COMPOSE_FILE ]]
      unchanged 1 ;;
    reader) choice=3; label=Reader
      run_ok $'3\nexample.invalid\n'
      requests "$common" "${reader[@]}"
      has '"listen": [":443"]' "$CADDY_CONF"
      [[ ! -e $MIHOMO_CONF ]]
      unchanged 1 ;;
  esac
  if [[ $name != reader ]]; then
    cmp "$repo/mihomo/mihomo.service" "$MIHOMO_SERVICE"
  fi
  if [[ -f $MIHOMO_CONF ]]; then
    sed -i 's/MATCH,DIRECT/MATCH,REJECT/' "$MIHOMO_CONF"
    echo '# preserve policy' >>"$MIHOMO_CONF"
    cp "$MIHOMO_CONF" "$root/original-yaml"
  fi
  if [[ -f $CADDY_CONF ]]; then
    sed -i 's/max-age=31536000/max-age=123456/' "$CADDY_CONF"
    cp "$CADDY_CONF" "$root/original-caddy"
  fi
  cp "$INFO_FILE" "$root/expected"
  run_ok "$choice"
  if [[ -f $MIHOMO_CONF ]]; then cmp -s "$MIHOMO_CONF" "$root/original-yaml"; fi
  if [[ -f $CADDY_CONF ]]; then cmp -s "$CADDY_CONF" "$root/original-caddy"; fi
  echo "PASS $name repeated deployment preserves custom files"
  cmp "$root/expected" "$INFO_FILE"
  run_ok $'4\n0\n5'
  capture "$label"
  has "$label" "$root/output"
  [[ $(grep -c '一键安装脚本' "$root/output") == 2 ]]
  case $name in
    vless)
      check_management '修改 VLESS UUID' '修改 VLESS 端口（当前 443，与 Reader 共用）' "$cert_item" "$mihomo_item" "${reader_items[@]}"
      ! has 'UUID：' "$root/output" || fail 'status credentials'
      run_ok $'4\n10\n\n1\n22222222-2222-4222-8222-222222222222'
      requests
      has '22222222-2222' "$MIHOMO_CONF"
      if has 'restart caddy' "$calls"; then fail 'UUID restarted caddy'; fi
      run_ok $'4\n2\n10443'
      requests
      has '10443' "$MIHOMO_CONF"
      has 'host}:10443' "$CADDY_CONF"
      has 'max-age=123456' "$CADDY_CONF"
      has 'MATCH,REJECT' "$MIHOMO_CONF"
      sed -E 's/uuid: .*/uuid: [redacted]/;s/port: 10443/port: 443/' "$MIHOMO_CONF" >"$root/redacted"
      sed -E 's/uuid: .*/uuid: [redacted]/' "$root/original-yaml" | cmp -s - "$root/redacted"
      sed 's/host}:10443/host}/' "$CADDY_CONF" | cmp -s - "$root/original-caddy"
      echo "PASS VLESS diff UUID [redacted] port 443 -> 10443 and redirect only"
      continue ;;
    ss)
      check_management "${ss_items[@]}" "$mihomo_item" '管理 WebView'
      if has 'Docker：' "$root/output"; then fail 'SS shows Docker'; fi
      unchanged $'3\nexample.invalid\n15000'
      run_ok $'3\nexample.invalid\n10443'
      requests "${reader[@]}"
      if has 'restart mihomo' "$calls"; then fail 'restarted SS'; fi ;;
    reader)
      check_management '修改 Reader 端口（当前 443）' "$cert_item" "${reader_items[@]}"
      if has 'Mihomo：' "$root/output"; then fail 'Reader shows Mihomo'; fi
      unchanged $'2\n443'
      run_ok $'2\n15000'
      requests "${ss[@]}"
      if grep -Eq 'restart caddy|compose up' "$calls"; then fail 'restarted Reader'; fi ;;
  esac
  if grep -Eq 'sync|docker-install|install-deps' "$calls"; then fail 'repeated setup'; fi
  unchanged 1
done

name=combined
run_ok $'4\n0\n5'
capture combined
check_management "${ss_items[@]}" '修改 Reader 端口（当前 443）' "$cert_item" "$mihomo_item" "${reader_items[@]}"
has 'Shadowsocks 2022 + Reader' "$root/output"
if grep -Eq '密码：|https://example.invalid' "$root/output"; then fail 'status credentials'; fi
cp "$CADDY_CONF" "$root/caddy-before"
cp "$COMPOSE_FILE" "$root/compose-before"
run_ok $'4\n1\nAAAAAAAAAAAAAAAAAAAAAA=='
requests
has 'AAAAAAAAAAAAAAAAAAAAAA==' "$INFO_FILE"
run_ok $'4\n2\n15555'
requests
has '15555' "$MIHOMO_CONF"
cmp "$CADDY_CONF" "$root/caddy-before"
cmp "$COMPOSE_FILE" "$root/compose-before"
cp "$MIHOMO_CONF" "$root/ss-before"
run_ok $'4\n3\n5443'
requests
has '"listen": [":5443"]' "$CADDY_CONF"
has 'host}:5443' "$CADDY_CONF"
cmp "$MIHOMO_CONF" "$root/ss-before"
cmp "$COMPOSE_FILE" "$root/compose-before"
run_ok 6
has 'https://example.invalid:5443' "$root/output"
requests
busy=15432
unchanged $'4\n2\n15432'
unchanged $'4\n3\n15555'
busy=""
run_ok $'4\n5\n1.19.34'
requests
run_ok $'4\n6\n2.11.9'
requests
(
  apt_update() { echo apt-update >>"$calls"; }
  dpkg-query() {
    [[ $3 == docker-ce || $3 == docker-ce-cli ]] || return 1
    if [[ $2 == *Status* ]]; then echo installed; elif [[ -f $root/upgraded ]]; then echo 2; else echo 1; fi
  }
  apt-cache() { echo 'Candidate: 2'; }
  apt-get() { echo "apt-get $*" >>"$calls"; if [[ $1 != -s ]]; then touch "$root/upgraded"; fi; }
  run_ok $'4\n7\n'
  has 'install --only-upgrade --no-remove docker-ce=2 docker-ce-cli=2' "$calls"
  if has 'compose up' "$calls"; then fail 'broad recovery'; fi
  requests
)
run_ok $'4\n8\n1.2.1'
requests reader/docker-compose.yaml
run_ok $'4\n4'
requests
has 'start caddy' "$calls"
run_ok $'4\n10\n\n0\n0'
has '请输入正确的数字' "$root/output"
for port in 80 8080 5443; do
  reset "conflict-$port"
  busy=$port
  run_fail $'3\nexample.invalid\n5443'
  tail -n 1 "$root/output"
  [[ ! -e $STATE_DIR && ! -s $calls && ! -s $downloads ]]
done
reset archive
APT_SOURCES_DIR=$root/sources
APT_SOURCES_LIST=$root/sources.list
APT_CONF_DIR=$root/apt.conf.d
OS_ID=debian
TEMPLATE_DIR=$root/cache
for OS_CODENAME in bookworm bullseye buster; do
  rm -f "$APT_SOURCES_LIST"
  : >"$downloads"
  TEMPLATE_DIR=$root/cache-$OS_CODENAME
  use_archive_sources
  if [[ $OS_CODENAME == bookworm ]]; then requests; else requests system/apt-archive.list; fi
done
: >"$downloads"
template_file system/chrony-google.conf
template_file system/chrony-google.conf
requests system/chrony-google.conf
missing=caddy/caddy.json
if template_file "$missing" >"$root/output"; then fail 'missing accepted'; fi
has "下载配置模板失败：$REPO_RAW/$missing" "$root/output"
echo 'PASS deployment combinations, refusals, version selection, port isolation, archive and template cache'

(
  update_kernel() { echo test-kernel; }
  install_bbr() { echo test-bbr; }
  update_script() { echo test-update; }
  for command in '7 test-kernel' '8 test-bbr' '9 test-update'; do
    run_ok "${command% *}"$'\n5'
    has "${command#* }" "$root/output"
    [[ $(grep -c '一键安装脚本' "$root/output") == 1 ]]
  done
  echo 'PASS one action per launch, menu 7, 8, 9 dispatch'
)

TEMPLATE_DIR=""
SCRIPT_DIR=$repo

for entry in plugin standalone; do
  if [[ $entry == plugin ]]; then validator=${COMPOSE_V2:-}; else validator=${COMPOSE_V1:-}; fi
  SCRIPT_DIR=$repo
  source "$repo/tests/deployment-ownership.sh"
  reset webview
  run_ok $'3\nexample.invalid\n443'
  requests
  [[ ! -e $WEBVIEW_DIR ]] || fail 'unexpected WebView'
  printf 'persistent data\n' >"$STATE_DIR/reader-data"
  echo 'CUSTOM=kept' >>"$READER_ENV"
  cp "$COMPOSE_FILE" "$root/before"
  SCRIPT_DIR=$root/download-only
  for failure in startup unhealthy; do
    echo "$failure" >"$STATE_DIR/fail-webview"
    run_fail $'4\n6\n1\n2.0.0'
    cmp "$COMPOSE_FILE" "$root/before"
    [[ ! -e $VERSION_FILE && ! -e $PROFILE_FILE && ! -e $TOKEN_FILE && ! -e $STATE_DIR/webview.container ]] || fail "$failure cleanup"
    has '已恢复原部署' "$root/output" || fail 'first rollback'
    echo "PASS $entry first attach rollback $failure"
  done
  run_ok $'4\n6\n1\n'
  requests webview/docker-compose.yaml webview/webview.env webview/webview-seccomp.json reader/docker-compose.yaml
  grep -Eq '^WEBVIEW_INTERACTIVE_TOKEN=[0-9a-f]{64}$' "$TOKEN_FILE"
  [[ $(grep -Fc '../webview/.token.env' "$COMPOSE_FILE") == 1 ]]
  [[ $(<"$VERSION_FILE") == 2.0.0-lite ]]
  cmp "$PROFILE_FILE" "$repo/webview/webview-seccomp.json"
  cp "$TOKEN_FILE" "$root/token"
  cp "$COMPOSE_FILE" "$root/before"
  cp "$STATE_DIR/reader.container" "$root/reader"
  for failure in startup unhealthy; do
    echo "$failure" >"$STATE_DIR/fail-webview"
    run_fail $'4\n6\n1\n2.0.1'
    cmp "$COMPOSE_FILE" "$root/before"
    cmp "$TOKEN_FILE" "$root/token"
    cmp "$STATE_DIR/reader.container" "$root/reader"
    has 'webview-next:2.0.0-lite sha256:webview-next:2.0.0-lite-default true healthy' "$STATE_DIR/webview.container"
    [[ $(<"$VERSION_FILE") == 2.0.0-lite ]]
    echo "PASS $entry update rollback $failure"
  done
  sed -i 's/ true healthy / false exited /' "$STATE_DIR/webview.container"
  echo startup >"$STATE_DIR/fail-webview"
  run_fail $'4\n6\n1\n2.0.1'
  has '2.0.0-lite-default false exited' "$STATE_DIR/webview.container"
  run_ok $'4\n6\n1\nv2.0.1'
  requests webview/docker-compose.yaml webview/webview-seccomp.json
  [[ $(<"$VERSION_FILE") == 2.0.1-lite ]]
  cmp "$TOKEN_FILE" "$root/token"
  has '2.0.1-lite-default false exited' "$STATE_DIR/webview.container"
  sed -i 's/ false exited / true healthy /' "$STATE_DIR/webview.container"
  run_ok $'4\n5\n1.3.0'
  requests reader/docker-compose.yaml
  touch "$root/fail-caddy"
  cp "$COMPOSE_FILE" "$root/before"
  run_fail 3
  has '已恢复原部署' "$root/output" || { tail -n 12 "$calls"; cat "$STATE_DIR/reader.container"; fail 'Reader recovery'; }
  cmp "$COMPOSE_FILE" "$root/before"
  rm "$root/fail-caddy"
  run_ok 3
  cmp "$TOKEN_FILE" "$root/token"
  has 'CUSTOM=kept' "$READER_ENV"
  has 'persistent data' "$STATE_DIR/reader-data"
  has 'reader-next:1.3.0' "$COMPOSE_FILE"
  has 'webview-next:2.0.1-lite' "$WEB_COMPOSE"
  run_ok 5
  capture webview
  has 'WebView：' "$root/output"
  if [[ $(uname -s) == Linux ]]; then
    stat -c '%a %n' "$STATE_DIR" "$INFO_FILE" "$TOKEN_FILE"
    [[ $(stat -c %a "$STATE_DIR") == 700 && $(stat -c %a "$INFO_FILE") == 600 && $(stat -c %a "$TOKEN_FILE") == 600 ]]
  fi
  echo "PASS $entry WebView token, version, data, Reader reinstall and stopped service recovery"
  # Compare target and sibling identities, including moved tags.
  test_images() {
    local service=$1 item=$2 sibling=$3 version=$4 other=$5 stage id
    local target_file=$STATE_DIR/$service.container
    cp "$STATE_DIR/$sibling.container" "$root/sibling"
    sha256sum "$TOKEN_FILE" "$PROFILE_FILE" "$STATE_DIR/reader-data" >"$root/fixed"
    if [[ $service == webview ]]; then fixture_latest=v$version; fi
    for stage in same newer older; do
      cp "$target_file" "$root/same"
      run_ok "4"$'\n'"$item"$'\n'"v$version"
      has "up -d --no-deps --force-recreate $service" "$calls" || fail force
      if cmp -s "$target_file" "$root/same"; then fail identical; fi
      cmp "$root/sibling" "$STATE_DIR/$sibling.container"
      echo "PASS $entry $service explicit $stage $(cat "$target_file")"
      if [[ $stage == same ]]; then local previous=$version; version=$other; else version=$previous; fi
    done
    local select="4"$'\n'"$item"$'\n'
    # First bring Reader onto latest. WebView already uses the resolved release.
    if [[ $service == reader ]]; then run_ok "$select"; fi
    cp "$target_file" "$root/same"
    run_ok "$select"
    cmp "$target_file" "$root/same"
    if has 'compose up' "$calls"; then fail noop; fi
    echo "PASS $entry $service Enter unchanged $(cat "$target_file")"
    if [[ $service == reader ]]; then
      echo 'NEW_SETTING=applied' >>"$READER_ENV"
      run_ok "$select"
      has 'up -d --no-deps --force-recreate reader' "$calls" || fail env
      if cmp -s "$target_file" "$root/same"; then fail environment; fi
      echo "PASS $entry changed reader.env $(cat "$target_file")"
    fi
    fixture_digest=updated
    run_ok "$select"
    has '-updated true' "$target_file" || fail changed
    echo "PASS $entry $service Enter changed $(cat "$target_file")"
    cmp "$root/sibling" "$STATE_DIR/$sibling.container"
    sha256sum "$INFO_FILE" "$VERSION_FILE" "$COMPOSE_FILE" "$READER_ENV" >>"$root/fixed"
    id=$(cut -d' ' -f2 "$target_file")
    for stage in pull unhealthy persist; do
      fixture_digest=moved
      if [[ $stage == pull ]]; then
        if [[ $service == reader ]]; then run_fail "${select}1.9.9"; else run_fail "${select}2.9.9"; fi
      elif [[ $stage == unhealthy ]]; then
        echo unhealthy >"$STATE_DIR/fail-$service"
        run_fail "$select"
      else
        (
          mv() {
            if [[ ${!#} == "$INFO_FILE" ]]; then return 1; fi
            command mv "$@"
          }
          run_fail "$select"
        )
      fi
      sha256sum -c --status "$root/fixed"
      cmp "$root/sibling" "$STATE_DIR/$sibling.container"
      has "$id true" "$target_file" || fail rollback
      [[ $(image_id "$(cut -d' ' -f1 "$target_file")") == "$id" ]]
      echo "PASS $entry $service $stage restored $(cat "$target_file"), sibling, data and files unchanged"
    done
    unset fixture_latest fixture_digest
  }
  test_images reader 5 webview 1.3.0 1.3.1
  test_images webview $'6\n1' reader 2.0.1 2.0.2
  source "$repo/tests/webview-cases.sh"
  source "$repo/tests/webview-plan2.sh"
  SCRIPT_DIR=$repo
done
