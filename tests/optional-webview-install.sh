#!/usr/bin/env bash
# Set COMPOSE_V1 and COMPOSE_V2 to validator executable paths to run real config checks.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export COMPOSE_ANSI=never

fail() { printf 'FAIL [%s/%s]: %s\n' "$entry" "$name" "$*" >&2; tail -n 25 "$calls" >&2; exit 1; }
expect() { "$@" || fail "expected: $*"; }
reject() { if "$@"; then fail "unexpected: $*"; fi; }
has() { grep -Fq -- "$1" "$2"; }
clear_calls() { : >"$calls"; }
no_webview_actions() {
  reject grep -Eq 'pull .*/webview-next:|^compose (up|stop|rm).*webview' "$calls"
}

reset() {
  name=$1
  STATE_DIR="$root/$entry-$name"
  mkdir -p "$STATE_DIR"
  COMPOSE_FILE=$STATE_DIR/docker-compose.yaml
  READER_ENV=$STATE_DIR/reader.env
  INFO_FILE=$STATE_DIR/info.conf
  calls=$STATE_DIR/calls
  fixture_mode=reality
  fixture_os=debian
  READER_VERSION=latest
  unset READER_INSTALL_VERSION
  printf 'persistent Reader data\n' >"$STATE_DIR/reader-data"
  clear_calls
}

# Intercept system preparation, keeping the installer menu and deployment code.
is_root() { :; }
detect_system() { OS_ID=$fixture_os; }
check_install_mode() { :; }
read_domain() { DOMAIN=example.invalid; }
read_port() { PORT=443; }
install_deps() { :; }
domain_check() { :; }
configure_chrony() { :; }
install_docker() { :; }
prepare_reality_ports() { :; }
disable_firewall() { :; }
configure_reality_ingress() { :; }
finish_reality_reinstall() { :; }
finish_reality_install() { configure_reality_ingress && save_info; }
wait_for_cert() { :; }
show_info() { :; }
systemctl() { :; }
flock() { [[ "$*" == '-x 9' ]]; }
sleep() { :; }
timeout() {
  [[ $1 != --kill-after=* ]] || shift
  shift
  "$@"
}
mv() {
  if [[ ${!#} == "$STATE_DIR/webview-version" && -e $STATE_DIR/fail-version-record ]]; then
    return 1
  fi
  command mv "$@"
}
reader_http_ready() {
  local failed
  if [[ -f $STATE_DIR/fail-reader-http-ref ]]; then
    read -r failed <"$STATE_DIR/fail-reader-http-ref"
    ! has "$failed " "$STATE_DIR/reader.container"
  fi
}
save_info() { printf '%s\n' "$READER_VERSION" >"$INFO_FILE"; }
load_info() { MODE=$fixture_mode; [[ -f $INFO_FILE ]]; }
installed_mode() { printf '%s\n' "$fixture_mode"; }
service_state() { echo running; }
mihomo_current_version() { echo fixture; }
caddy_current_version() { echo fixture; }
docker_current_version() { echo fixture; }
docker_package() { echo docker-ce; }
time_sync_state() { echo fixture; }
now_time() { echo fixture; }
cert_exists() { return 1; }
congestion_state() { echo fixture; }
github_latest_tag() { echo "latest $1" >>"$calls"; echo v1.1.0; }

image_id() {
  if [[ -f $STATE_DIR/${1##*/}.tag ]]; then
    cat "$STATE_DIR/${1##*/}.tag"
  else
    printf 'sha256:%s-%s\n' "${1##*/}" default
  fi
}

docker() {
  case "$1" in
    compose) shift; [[ $entry == plugin ]] && mock_compose "$@" ;;
    pull)
      echo "pull $2" >>"$calls"
      [[ $2 != *:missing ]] && echo "sha256:${2##*/}-default" >"$STATE_DIR/${2##*/}.tag"
      ;;
    image)
      if [[ $2 == tag ]]; then
        echo "$3" >"$STATE_DIR/${4##*/}.tag"
      elif [[ $4 == '{{.Id}}' ]]; then
        image_id "$5"
      else
        echo "label $5" >>"$calls"
        case "$5" in
          *reader-next:latest-*|*reader-next:1.2.1-*) echo 1 ;;
          *) echo '<no value>' ;;
        esac
      fi
      ;;
    info) echo '["name=seccomp,profile=builtin"]' ;;
    exec)
      if [[ $2 == -i ]]; then
        cat >/dev/null
        [[ ! -e $STATE_DIR/fail-render ]] || { echo fixture-private-diagnostic; return 1; }
      else
        [[ ! -e $STATE_DIR/fail-http ]] || { echo fixture-private-diagnostic; return 1; }
      fi
      ;;
    ps)
      if [[ -f $STATE_DIR/webview.container ]]; then echo 'webview-id False'; fi
      ;;
    inspect)
      local format="" service ref id running health generation
      if [[ $2 == -f ]]; then format=$3; shift 2; fi
      case "$2" in
        reader-next|reader-id) service=reader ;;
        webview-id) service=webview ;;
        *) return 1 ;;
      esac
      [[ -f $STATE_DIR/$service.container ]] || return 1
      read -r ref id running health generation <"$STATE_DIR/$service.container"
      case "$format" in
        *com.docker.compose.project*) echo reader-next ;;
        *State.Health*)
          if [[ -f $STATE_DIR/check-first-attach-readiness ]]; then
            [[ ! -e $STATE_DIR/webview-version ]] || return 1
            printf 'readiness %s %s\n' "$service" "$health" >>"$calls"
          fi
          echo "$health"
          ;;
        *Config.Env*) if [[ -f $STATE_DIR/$service.token ]]; then sed 's/^.*$/"&"/' "$STATE_DIR/$service.token"; fi ;;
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
  [[ $1 == -p && $2 == reader-next && $3 == -f ]] || return 1
  local file=$4 service ref id old_running health running generation=0 cli_path=$4
  local token_env=$STATE_DIR/webview-verification.env
  shift 4
  service=${!#}
  case "$1" in
    config)
      if [[ -n $validator ]]; then
        if command -v cygpath >/dev/null; then cli_path=$(cygpath -aw "$file"); fi
        "$validator" -p reader-next -f "$cli_path" "$@" 2>>"$calls"
      elif [[ $# == 1 ]]; then
        if [[ -f $token_env ]] && has webview-verification.env "$file"; then
          awk '
            function finish() {
              if (service != "") {
                print "    environment:"
                print "      WEBVIEW_INTERACTIVE_TOKEN: " value
              }
              service = ""
            }
            NR == FNR { sub(/^[^=]+=/, ""); token = $0; next }
            /^services:/ { print; next }
            /^  (reader|webview):/ { finish(); print; service = $1; value = token; next }
            /^      WEBVIEW_INTERACTIVE_TOKEN:/ { value = $2 }
            /^[^[:space:]#]/ { finish() }
            END { finish() }
          ' "$token_env" "$file"
        else
          cat "$file"
        fi
      else
        has '  reader:' "$file"
      fi
      ;;
    up)
      echo "compose $*" >>"$calls"
      case "$*" in
        "up -d --no-deps $service"|"up --no-start --no-deps $service"|\
        "up -d --no-deps --force-recreate $service"|"up --no-start --no-deps --force-recreate $service") ;;
        *) return 1 ;;
      esac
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
        if [[ $* == *--no-start* ]]; then running=$old_running; fi
      elif [[ $* == *--no-start* ]]; then
        running=false
      fi
      health=running
      if [[ $service == webview ]]; then health=healthy; fi
      ((generation+=1))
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
      if [[ -f $token_env ]] && resolved_service "$service" "$file" | grep -q 'webview-verification.env'; then
        cp "$token_env" "$STATE_DIR/$service.token"
      else
        rm -f "$STATE_DIR/$service.token"
      fi
      ;;
    ps)
      if [[ -f $STATE_DIR/$service.container ]]; then echo "$service-id"; fi
      ;;
    stop)
      echo "compose $*" >>"$calls"
      sed -Ei 's/ (true|false) [^ ]* / false exited /' "$STATE_DIR/$service.container"
      ;;
    rm)
      echo "compose $*" >>"$calls"
      [[ $* == "rm -f -s $service" ]] && rm -f "$STATE_DIR/$service.container"
      ;;
    *) return 1 ;;
  esac
}

run_ok() { menu <<<"$1" >"$STATE_DIR/menu.log" 2>&1 || { cat "$STATE_DIR/menu.log" >&2; fail "menu $1 failed"; }; }
run_fail() { if menu <<<"$1" >"$STATE_DIR/menu.log" 2>&1; then fail "menu $1 succeeded"; fi; }
install_reader() { READER_INSTALL_VERSION=$1; run_ok 1; }
install_webview() { run_ok $'8\n2\nv1.0.0'; }
snapshot() { cp "$COMPOSE_FILE" "$STATE_DIR/before.yaml"; }
config_unchanged() { expect cmp -s "$COMPOSE_FILE" "$STATE_DIR/before.yaml"; }
data_intact() { expect has 'persistent Reader data' "$STATE_DIR/reader-data"; }

resolved_service() {
  awk -v service="$1" '
    /^[^[:space:]]/ { services = ($0 == "services:"); selected = 0 }
    services && /^  [^[:space:]]/ { selected = ($1 == service ":") }
    selected { print }
  ' "$2"
}

for entry in plugin standalone; do
  if [[ $entry == plugin ]]; then validator=${COMPOSE_V2:-}; else validator=${COMPOSE_V1:-}; fi

  for tag in latest 1.2.1; do
    reset "fresh-$tag"
    if [[ $tag == latest ]]; then run_ok 1; else install_reader "$tag"; fi
    expect has "$READER_IMAGE:$tag" "$COMPOSE_FILE"
    reject has '  webview:' "$COMPOSE_FILE"
    no_webview_actions
  done
  printf 'PASS %s AC-01 default and compatible fresh installs\n' "$entry"

  reset reader-only
  install_reader 1.2.0
  printf 'stale\n' >"$STATE_DIR/webview-version"
  clear_calls
  run_ok $'8\n1\nv1.2.1'
  expect has "$READER_IMAGE:1.2.1" "$COMPOSE_FILE"
  expect has 'stale' "$STATE_DIR/webview-version"
  reject has '  webview:' "$COMPOSE_FILE"
  no_webview_actions

  reset legacy-combined
  install_reader 1.2.1
  install_webview
  if [[ $entry == standalone ]]; then printf 'version: "2.3"\n' >"$COMPOSE_FILE"; else : >"$COMPOSE_FILE"; fi
  sed 's/{{READER_VERSION}}/1.2.1/g; s/{{WEBVIEW_VERSION}}/1.0.0/g' "$repo/docker/docker-compose.webview.yaml" >>"$COMPOSE_FILE"
  cp "$STATE_DIR/webview.container" "$STATE_DIR/webview.expected"
  clear_calls
  run_ok $'8\n1\n1.2.1'
  expect cmp -s "$STATE_DIR/webview.expected" "$STATE_DIR/webview.container"
  no_webview_actions
  sed -i 's/ true healthy / false exited /' "$STATE_DIR/webview.container"
  cp "$STATE_DIR/webview.container" "$STATE_DIR/webview.expected"
  snapshot
  for tag in 1.2.0 1.2.1; do
    clear_calls
    run_ok "$(printf '8\n1\n%s' "$tag")"
    expect has "$READER_IMAGE:$tag" "$COMPOSE_FILE"
    expect cmp -s "$STATE_DIR/webview.expected" "$STATE_DIR/webview.container"
    diff -u <(sed '/^    image: .*reader-next:/d' "$STATE_DIR/before.yaml") \
      <(sed '/^    image: .*reader-next:/d' "$COMPOSE_FILE") || fail 'changed existing Compose settings'
    no_webview_actions
  done
  clear_calls
  run_ok 1
  expect cmp -s "$STATE_DIR/webview.expected" "$STATE_DIR/webview.container"
  no_webview_actions
  # The existing project stays intact even when its Reader container was removed.
  rm "$STATE_DIR/reader.container"
  clear_calls
  run_ok $'8\n1\n1.2.0'
  expect has "$READER_IMAGE:1.2.0" "$COMPOSE_FILE"
  expect has "$WEBVIEW_IMAGE:1.0.0" "$COMPOSE_FILE"
  expect cmp -s "$STATE_DIR/webview.expected" "$STATE_DIR/webview.container"
  no_webview_actions
  printf 'PASS %s AC-02 Reader update, downgrade, reinstall and recovery with running or stopped legacy WebView\n' "$entry"

  reset webview-opt-in
  install_reader 1.2.1
  if [[ $entry == standalone ]]; then sed -i 's/^version: "2.3"/version: "3.3"/' "$COMPOSE_FILE"; fi
  sed -i '/^    logging:/i\    environment:\n    - KEEP_ME=value\n    - REMOTE_WEBVIEW_URL=old' "$COMPOSE_FILE"
  cp "$READER_ENV" "$STATE_DIR/reader.env.expected"
  echo sha256:reader-next:1.2.1-moved >"$STATE_DIR/reader-next:1.2.1.tag"
  clear_calls
  run_ok $'8\n2\n\n'
  expect has 'latest 1432433gg/webview-next' "$calls"
  expect has 'REMOTE_WEBVIEW_URL=http://webview:8050' "$COMPOSE_FILE"
  expect has 'KEEP_ME=value' "$COMPOSE_FILE"
  reject has 'REMOTE_WEBVIEW_URL=old' "$COMPOSE_FILE"
  expect has '127.0.0.1:8080:8080' "$COMPOSE_FILE"
  expect has 'reader-data:/app/storage' "$COMPOSE_FILE"
  expect cmp -s "$READER_ENV" "$STATE_DIR/reader.env.expected"
  expect has "$READER_IMAGE:1.2.1 sha256:reader-next:1.2.1-default" "$STATE_DIR/reader.container"
  expect has "$WEBVIEW_IMAGE:1.1.0" "$STATE_DIR/webview.container"
  expect has '1.1.0' "$STATE_DIR/webview-version"
  [[ $(sed -n '/^  webview:/,/^  reader:/p' "$COMPOSE_FILE") != *ports:* ]] || fail 'WebView has a host port'
  data_intact
  run_ok $'8\n1\n1.2.0'
  cp "$STATE_DIR/reader.container" "$STATE_DIR/reader.expected"
  clear_calls
  run_ok $'8\n2\nv1.2.0'
  reject has 'latest ' "$calls"
  reject has 'compose up -d --no-deps reader' "$calls"
  expect cmp -s "$STATE_DIR/reader.expected" "$STATE_DIR/reader.container"
  expect has "$WEBVIEW_IMAGE:1.2.0" "$STATE_DIR/webview.container"
  expect has '1.2.0' "$STATE_DIR/webview-version"
  run_ok 7
  expect grep -Eq 'WebView：.*1\.2\.0' "$STATE_DIR/menu.log"

  reset first-explicit
  install_reader 1.2.1
  install_webview
  expect has "$WEBVIEW_IMAGE:1.0.0" "$STATE_DIR/webview.container"
  reject has 'latest ' "$calls"
  rm "$STATE_DIR/webview.container"
  run_ok $'8\n2\n1.1.0'
  expect has "$WEBVIEW_IMAGE:1.1.0" "$STATE_DIR/webview.container"
  [[ $(grep -c '^  webview:' "$COMPOSE_FILE") == 1 ]] || fail 'duplicated the configured service'
  printf 'PASS %s AC-03 first install with Enter and explicit tags, private wiring, independent update and status\n' "$entry"

  reset workspace-verification
  install_reader latest
  token_file=$STATE_DIR/webview-verification.env
  reject test -e "$token_file"
  install_webview
  reject test -e "$token_file"
  snapshot
  echo startup >"$STATE_DIR/fail-reader"
  run_fail $'8\n2\n1.1.0'
  config_unchanged
  expect has "$WEBVIEW_IMAGE:1.0.0" "$STATE_DIR/webview.container"
  reject test -e "$token_file"
  run_ok $'8\n2\n1.1.0'
  expect grep -Eq '^WEBVIEW_INTERACTIVE_TOKEN=[0-9a-f]{64}$' "$token_file"
  [[ $(stat -c %a "$token_file") == 600 ]] || fail 'workspace token permissions'
  for service in reader webview; do
    resolved_service "$service" "$COMPOSE_FILE" >"$STATE_DIR/$service.source"
    expect has 'webview-verification.env' "$STATE_DIR/$service.source"
  done
  expect has 'reader.env' "$STATE_DIR/reader.source"
  reject grep -qFf "$token_file" "$COMPOSE_FILE" "$STATE_DIR/menu.log" "$calls"
  if [[ -n $validator ]]; then
    compose config | awk '
      NR == FNR { sub(/^[^=]+=/, ""); token = $0; next }
      /^  [^[:space:]]+:/ { service = $1; sub(/:$/, "", service) }
      /^      WEBVIEW_INTERACTIVE_TOKEN:/ && $2 == token { valid[service] = 1 }
      END { exit !(valid["reader"] && valid["webview"]) }
    ' "$token_file" - || fail 'both services must resolve the shared workspace token'
  fi
  cp "$token_file" "$STATE_DIR/saved-token"
  clear_calls
  snapshot
  run_ok $'8\n2\n1.1.0'
  config_unchanged
  reject grep -q '^compose up ' "$calls"
  run_ok 1
  expect cmp -s "$token_file" "$STATE_DIR/saved-token"
  [[ $(grep -c 'webview-verification.env' "$COMPOSE_FILE") == 2 ]] || fail 'unexpected verification env references'
  data_intact
  printf 'PASS %s workspace token migration, rollback, same-version update and Reader reinstall\n' "$entry"

  reset same-version-compose-drift
  install_reader 1.2.1
  install_webview
  snapshot
  run_ok $'8\n2\n1.1.1'
  token_file=$STATE_DIR/webview-verification.env
  cp "$token_file" "$STATE_DIR/saved-token"
  for service in reader webview; do
    expect cmp -s "$token_file" "$STATE_DIR/$service.token"
    cp "$STATE_DIR/$service.container" "$STATE_DIR/$service.before"
  done
  sed 's|webview-next:1.0.0|webview-next:1.1.1|' "$STATE_DIR/before.yaml" >"$COMPOSE_FILE"
  snapshot
  reject has 'webview-verification.env' "$COMPOSE_FILE"
  touch "$STATE_DIR/fail-version-record"
  clear_calls
  run_fail $'8\n2\n1.1.1'
  expect has '保存 WebView 版本失败' "$STATE_DIR/menu.log"
  config_unchanged
  reject grep -Eq '^(pull |compose (up|stop|rm))' "$calls"
  expect grep -Fxq '1.1.1' "$STATE_DIR/webview-version"
  rm "$STATE_DIR/fail-version-record"

  clear_calls
  run_ok $'8\n2\n1.1.1'
  expect has '验证配置已同步' "$STATE_DIR/menu.log"
  for service in reader webview; do
    resolved_service "$service" "$COMPOSE_FILE" >"$STATE_DIR/$service.source"
    expect has 'webview-verification.env' "$STATE_DIR/$service.source"
    expect cmp -s "$STATE_DIR/$service.before" "$STATE_DIR/$service.container"
    expect cmp -s "$token_file" "$STATE_DIR/$service.token"
  done
  expect cmp -s "$token_file" "$STATE_DIR/saved-token"
  expect webview_workspace_env_matches "$COMPOSE_FILE"
  reject grep -Eq '^(pull |compose (up|stop|rm))' "$calls"
  reject grep -qFf "$token_file" "$STATE_DIR/menu.log" "$calls"
  data_intact
  printf 'PASS %s same-version repairs saved Compose references without recreating matching containers\n' "$entry"

  reset stopped-reader-companion-repair
  install_reader 1.2.1
  run_ok $'8\n2\n1.1.1'
  compose stop reader
  cp "$STATE_DIR/reader.container" "$STATE_DIR/reader.before"
  cp "$STATE_DIR/reader.token" "$STATE_DIR/reader.before-token"
  printf 'WEBVIEW_INTERACTIVE_TOKEN=stale-companion\n' >"$STATE_DIR/webview.token"
  snapshot
  clear_calls
  run_ok $'8\n1\n1.2.1'
  expect has '保持停止' "$STATE_DIR/menu.log"
  expect cmp -s "$STATE_DIR/reader.before" "$STATE_DIR/reader.container"
  expect cmp -s "$STATE_DIR/reader.before-token" "$STATE_DIR/reader.token"
  expect cmp -s "$STATE_DIR/webview-verification.env" "$STATE_DIR/webview.token"
  expect has 'compose up -d --no-deps --force-recreate webview' "$calls"
  reject grep -Eq '^(pull |compose (up|stop|rm).* reader$)' "$calls"
  config_unchanged
  data_intact
  printf 'PASS %s companion-only same-version repair leaves stopped Reader and its image intact\n' "$entry"

  reset workspace-fresh
  install_reader latest
  sed -i '/^    env_file:$/,+1c\    env_file: [reader.env]' "$COMPOSE_FILE"
  run_ok $'8\n2\n1.1.0'
  expect has 'env_file: [reader.env, webview-verification.env]' "$COMPOSE_FILE"
  expect grep -Eq '^WEBVIEW_INTERACTIVE_TOKEN=[0-9a-f]{64}$' "$STATE_DIR/webview-verification.env"
  printf 'PASS %s first compatible WebView install with a flow-style Reader env file\n' "$entry"

  reset stale-runtime
  install_reader 1.2.1
  run_ok $'8\n2\n1.1.1'
  token_file=$STATE_DIR/webview-verification.env
  cp "$token_file" "$STATE_DIR/saved-token"
  printf 'WEBVIEW_INTERACTIVE_TOKEN=stale-fixture\n' >"$STATE_DIR/reader.token"
  rm "$STATE_DIR/webview.token"
  sed -i 's/ true healthy / false exited /' "$STATE_DIR/webview.container"
  snapshot
  clear_calls
  run_ok $'8\n2\n1.1.1'
  config_unchanged
  expect cmp -s "$token_file" "$STATE_DIR/saved-token"
  expect cmp -s "$token_file" "$STATE_DIR/reader.token"
  expect cmp -s "$token_file" "$STATE_DIR/webview.token"
  expect has 'compose up --no-start --no-deps --force-recreate webview' "$calls"
  expect has 'compose up -d --no-deps --force-recreate reader' "$calls"
  expect has ' false exited ' "$STATE_DIR/webview.container"
  reject grep -q '^pull ' "$calls"
  reject has 'stale-fixture' "$STATE_DIR/menu.log"
  reject grep -qFf "$token_file" "$STATE_DIR/menu.log" "$calls"
  data_intact
  clear_calls
  run_ok $'8\n2\n1.1.1'
  reject grep -q '^compose up ' "$calls"
  expect has ' false exited ' "$STATE_DIR/webview.container"
  printf 'PASS %s repairs stale same-image runtime settings and keeps a deliberately stopped WebView stopped\n' "$entry"

  clear_calls
  rm "$token_file"
  run_fail $'8\n1\n1.2.1'
  expect has '托管验证密钥文件缺失或无效' "$STATE_DIR/menu.log"
  run_fail $'8\n2\n1.1.1'
  expect has '托管验证密钥文件缺失或无效' "$STATE_DIR/menu.log"
  config_unchanged
  reject grep -Eq '^(pull |compose (up|stop|rm))' "$calls"
  printf 'secret-corrupt-fixture\n' >"$token_file"
  run_fail $'8\n2\n1.1.1'
  reject has 'secret-corrupt-fixture' "$STATE_DIR/menu.log"
  reject grep -Eq '^(pull |compose (up|stop|rm))' "$calls"
  cp "$STATE_DIR/saved-token" "$token_file"
  printf 'PASS %s missing and invalid managed token fail before image or container changes\n' "$entry"

  printf 'WEBVIEW_INTERACTIVE_TOKEN=stale-companion\n' >"$STATE_DIR/webview.token"
  clear_calls
  run_ok $'8\n1\n1.2.1'
  expect has 'compose up --no-start --no-deps --force-recreate webview' "$calls"
  reject grep -q '^pull ' "$calls"
  expect cmp -s "$token_file" "$STATE_DIR/webview.token"
  expect has ' false exited ' "$STATE_DIR/webview.container"
  data_intact

  sed -i 's/ false exited / true healthy /' "$STATE_DIR/webview.container"
  touch "$STATE_DIR/fail-render"
  run_ok $'8\n3'
  expect has 'Reader 本机 HTTP 可用' "$STATE_DIR/menu.log"
  expect has 'WebView 服务 HTTP 可用' "$STATE_DIR/menu.log"
  expect has 'Chromium 测试页渲染失败' "$STATE_DIR/menu.log"
  reject has 'fixture-private-diagnostic' "$STATE_DIR/menu.log"
  reject grep -qFf "$token_file" "$STATE_DIR/menu.log" "$calls"
  rm "$STATE_DIR/fail-render"
  run_ok $'8\n3'
  expect has 'Chromium 已渲染本机测试页' "$STATE_DIR/menu.log"
  printf 'PASS %s Reader update repairs the companion and diagnostics separate HTTP from Chromium\n' "$entry"

  reset workspace-override
  install_reader latest
  install_webview
  sed -i '/^  webview:$/a\    environment:\n      WEBVIEW_INTERACTIVE_TOKEN: "fixture-overrides-the-shared-secret"' "$COMPOSE_FILE"
  snapshot
  clear_calls
  run_fail $'8\n2\n1.1.0'
  config_unchanged
  expect has '未读取同一份验证密钥' "$STATE_DIR/menu.log"
  reject test -e "$STATE_DIR/webview-verification.env"
  no_webview_actions
  printf 'PASS %s preserves existing containers when a Compose entry overrides the shared token\n' "$entry"


  if [[ -n $validator ]]; then
    reset explicit-network
    install_reader 1.2.1
    sed -i '/^    logging:/i\    networks: [reader-lan]' "$COMPOSE_FILE"
    printf '\nnetworks:\n  reader-lan: {}\n' >>"$COMPOSE_FILE"
    expect compose config -q
    install_webview
    compose config | tr -d '\r' >"$STATE_DIR/resolved.yaml"
    expect has '    networks: [reader-lan]' "$COMPOSE_FILE"
    for service in reader webview; do
      resolved_service "$service" "$STATE_DIR/resolved.yaml" >"$STATE_DIR/$service.resolved"
      expect has '      reader-lan:' "$STATE_DIR/$service.resolved"
    done
    reject has '    ports:' "$STATE_DIR/webview.resolved"
    expect has '1.0.0' "$STATE_DIR/webview-version"

    reset network-settings
    install_reader 1.2.1
    sed -i '/^    logging:/i\    networks:\n      reader-lan:\n        aliases: [reader-custom]' "$COMPOSE_FILE"
    printf '\nnetworks:\n  reader-lan: {}\n' >>"$COMPOSE_FILE"
    expect compose config -q
    install_webview
    compose config | tr -d '\r' >"$STATE_DIR/resolved.yaml"
    resolved_service reader "$STATE_DIR/resolved.yaml" >"$STATE_DIR/reader.resolved"
    expect has 'reader-custom' "$STATE_DIR/reader.resolved"
    expect has '1.0.0' "$STATE_DIR/webview-version"

    reset flow-environment
    install_reader 1.2.1
    sed -i '/^    logging:/i\    environment: { TZ: Asia/Shanghai, NOTE: "keep, including comma", REMOTE_WEBVIEW_URL: old }' "$COMPOSE_FILE"
    expect compose config -q
    install_webview
    compose config | tr -d '\r' >"$STATE_DIR/resolved.yaml"
    resolved_service reader "$STATE_DIR/resolved.yaml" >"$STATE_DIR/reader.resolved"
    expect has 'TZ: Asia/Shanghai' "$STATE_DIR/reader.resolved"
    expect has 'NOTE: keep, including comma' "$STATE_DIR/reader.resolved"
    expect has 'REMOTE_WEBVIEW_URL: http://webview:8050' "$STATE_DIR/reader.resolved"
    expect has '1.0.0' "$STATE_DIR/webview-version"

    for form in multiline-map anchored-map flow-sequence multiline-sequence; do
      reset "$form"
      install_reader 1.2.1
      case "$form" in
        multiline-map)
          sed -i '/^    logging:/i\    environment: { TZ: Asia/Shanghai,\n      NOTE: keep }' "$COMPOSE_FILE"
          ;;
        anchored-map)
          sed -i '/^    logging:/i\    environment: \&reader_defaults { TZ: Asia/Shanghai, NOTE: keep, REMOTE_WEBVIEW_URL: original }' "$COMPOSE_FILE"
          sed -i '/^volumes:/i\  consumer:\n    image: example.invalid/consumer:fixture\n    environment: *reader_defaults' "$COMPOSE_FILE"
          ;;
        flow-sequence)
          sed -i '/^    logging:/i\    environment: ["TZ=Asia/Shanghai", "NOTE=keep"]' "$COMPOSE_FILE"
          ;;
        multiline-sequence)
          sed -i '/^    logging:/i\    environment: ["TZ=Asia/Shanghai", # list continues\n      "NOTE=keep],#value", "REMOTE_WEBVIEW_URL=original", # trailing separator\n      ]' "$COMPOSE_FILE"
          ;;
      esac
      expect compose config -q
      if [[ $form == anchored-map ]]; then
        compose config | tr -d '\r' | resolved_service consumer /dev/stdin >"$STATE_DIR/consumer.before"
        expect has 'REMOTE_WEBVIEW_URL: original' "$STATE_DIR/consumer.before"
      fi
      touch "$STATE_DIR/check-first-attach-readiness"
      install_webview
      compose config | tr -d '\r' >"$STATE_DIR/resolved.yaml"
      resolved_service reader "$STATE_DIR/resolved.yaml" >"$STATE_DIR/reader.resolved"
      resolved_service webview "$STATE_DIR/resolved.yaml" >"$STATE_DIR/webview.resolved"
      expect has 'TZ: Asia/Shanghai' "$STATE_DIR/reader.resolved"
      expect has 'NOTE: keep' "$STATE_DIR/reader.resolved"
      expect has 'REMOTE_WEBVIEW_URL: http://webview:8050' "$STATE_DIR/reader.resolved"
      if [[ $form == anchored-map ]]; then
        resolved_service consumer "$STATE_DIR/resolved.yaml" >"$STATE_DIR/consumer.after"
        expect cmp -s "$STATE_DIR/consumer.before" "$STATE_DIR/consumer.after"
      elif [[ $form == multiline-sequence ]]; then
        expect has 'NOTE: keep],#value' "$STATE_DIR/reader.resolved"
      fi
      [[ $(webview_attachment_network "$COMPOSE_FILE") == 'shared default' ]] || fail 'missing shared default network'
      reject has '    ports:' "$STATE_DIR/webview.resolved"
      expect has 'readiness webview healthy' "$calls"
      expect has 'readiness reader running' "$calls"
      expect has '1.0.0' "$STATE_DIR/webview-version"
    done

    reset unshared-external
    install_reader 1.2.1
    sed -i '/^    logging:/i\    networks: [reader-lan]' "$COMPOSE_FILE"
    printf '\nnetworks:\n  reader-lan:\n    external: true\n' >>"$COMPOSE_FILE"
    expect compose config -q
    snapshot
    clear_calls
    run_fail $'8\n2\n1.0.0'
    config_unchanged
    no_webview_actions
    reject test -e "$STATE_DIR/webview-version"
    printf 'PASS %s AC-03 review regressions: shared project network, network aliases, anchored and unanchored mappings, and flow sequences\n' "$entry"
  fi

  reset guard-fresh
  fixture_mode=""
  run_ok 8
  expect has '请先通过菜单 1 或 2 完成安装' "$STATE_DIR/menu.log"
  no_webview_actions
  reset guard-ss
  fixture_mode=ss
  touch "$INFO_FILE"
  run_fail $'8\n1\n1.2.1'
  expect has '没有这一项' "$STATE_DIR/menu.log"
  run_fail $'8\n2\n1.0.0'
  expect has '没有这一项' "$STATE_DIR/menu.log"
  reject grep -Eq '^pull|^compose (up|stop|rm)' "$calls"
  reject test -e "$COMPOSE_FILE"
  run_ok 7
  expect has 'Shadowsocks 2022' "$STATE_DIR/menu.log"
  reject has 'WebView：' "$STATE_DIR/menu.log"
  reset guard-reader
  install_reader 1.2.0
  snapshot
  run_fail $'8\n2\n1.0.0'
  expect has 'Reader 管理（菜单 8）中的选项 1' "$STATE_DIR/menu.log"
  config_unchanged
  no_webview_actions
  printf 'PASS %s AC-04 fresh host, Shadowsocks, incompatible Reader guards\n' "$entry"

  reset first-failure
  install_reader 1.2.1
  snapshot
  cp "$STATE_DIR/reader.container" "$STATE_DIR/reader.expected"
  printf 'stale\n' >"$STATE_DIR/webview-version"
  run_fail $'8\n2\ninvalid:tag'
  config_unchanged
  run_fail $'8\n2\nmissing'
  config_unchanged
  for failure in startup unhealthy; do
    echo "$failure" >"$STATE_DIR/fail-webview"
    run_fail $'8\n2\n1.0.0'
    config_unchanged
    expect cmp -s "$STATE_DIR/reader.expected" "$STATE_DIR/reader.container"
    reject test -e "$STATE_DIR/webview.container"
    reject test -e "$STATE_DIR/webview-seccomp.json"
    expect has 'stale' "$STATE_DIR/webview-version"
  done
  echo startup >"$STATE_DIR/fail-reader"
  clear_calls
  run_fail $'8\n2\n1.0.0'
  config_unchanged
  expect has "$READER_IMAGE:1.2.1 sha256:reader-next:1.2.1-default true running 3" "$STATE_DIR/reader.container"
  reject test -e "$STATE_DIR/webview.container"
  expect has 'stale' "$STATE_DIR/webview-version"
  data_intact
  install_webview
  snapshot
  for running in true false; do
    if [[ $running == false ]]; then sed -i 's/ true healthy / false exited /' "$STATE_DIR/webview.container"; fi
    clear_calls
    echo unhealthy >"$STATE_DIR/fail-webview"
    run_fail $'8\n2\n1.1.0'
    config_unchanged
    expect has "$WEBVIEW_IMAGE:1.0.0 sha256:webview-next:1.0.0-default $running" "$STATE_DIR/webview.container"
    expect has '1.0.0' "$STATE_DIR/webview-version"
    reject has 'compose up -d --no-deps reader' "$calls"
  done
  data_intact
  printf 'PASS %s AC-05 invalid/missing tag, first-install startup and health failures, Reader rollback, running and stopped WebView rollback\n' "$entry"

  reset reader-http-readiness
  install_reader 1.2.1
  snapshot
  printf '%s:1.2.5\n' "$READER_IMAGE" >"$STATE_DIR/fail-reader-http-ref"
  run_fail $'8\n1\n1.2.5'
  config_unchanged
  expect has "$READER_IMAGE:1.2.1" "$STATE_DIR/reader.container"
  expect has 'Reader 启动或健康检查失败' "$STATE_DIR/menu.log"
  expect has '1.2.1' "$INFO_FILE"
  data_intact
  printf 'PASS %s running Reader with no HTTP response rolls back image, Compose and version metadata\n' "$entry"

  reset config-validation
  install_reader 1.2.1
  install_webview
  expect cmp -s "$repo/docker/webview-seccomp.json" "$STATE_DIR/webview-seccomp.json"
  expect has '8.  Reader 管理' "$repo/README.md"
  expect has '1. 更新 / 指定版本 Reader' "$repo/README.md"
  expect has '2. 安装 / 更新 / 指定版本 WebView' "$repo/README.md"
  reject grep -Eq '^15\.' "$repo/README.md"
  snapshot
  clear_calls
  run_ok $'8\n0\n7'
  [[ $(grep -c '8\..*Reader 管理' "$STATE_DIR/menu.log") == 2 ]] || fail 'did not return to main menu'
  expect has '更新 / 指定版本 Reader' "$STATE_DIR/menu.log"
  expect has '安装 / 更新 / 指定版本 WebView' "$STATE_DIR/menu.log"
  expect has '返回主菜单' "$STATE_DIR/menu.log"
  expect has 'WebView：' "$STATE_DIR/menu.log"
  run_ok $'8\ninvalid'
  expect has '请输入正确的数字' "$STATE_DIR/menu.log"
  run_ok 8
  reject has '请输入正确的数字' "$STATE_DIR/menu.log"
  run_ok 15
  expect has '请输入正确的数字' "$STATE_DIR/menu.log"
  sed -E $'s/\033\\[[0-9;]*m//g' "$STATE_DIR/menu.log" |
    grep -E '^[0-9]+\.' >"$STATE_DIR/menu.rows"
  awk '/^Reader 管理（8）$/ { exit } /^[0-9]+\./ { print }' "$repo/README.md" >"$STATE_DIR/readme.rows"
  expect cmp -s "$STATE_DIR/menu.rows" "$STATE_DIR/readme.rows"
  [[ $(cut -d. -f1 "$STATE_DIR/menu.rows") == "$(seq 1 14; echo 0)" ]] || fail 'unexpected main menu numbering'
  (menu <<<0 >"$STATE_DIR/menu.log" 2>&1; exit 99) || fail 'main menu 0 did not exit'
  reject test -s "$calls"

  (
    update_reader() { echo reader >>"$calls"; }
    update_webview() { echo webview >>"$calls"; }
    update_mihomo() { echo mihomo >>"$calls"; }
    update_caddy() { echo caddy >>"$calls"; }
    update_docker() { echo docker >>"$calls"; }
    reissue_cert() { echo certificate >>"$calls"; }
    update_kernel() { echo kernel >>"$calls"; }
    install_bbr() { echo bbr >>"$calls"; }

    run_ok $'8\n1'
    run_ok $'8\n2'
    for number in 9 10 11 12 13 14; do run_ok "$number"; done
    [[ $(cat "$calls") == $'reader\nwebview\nmihomo\ncaddy\ndocker\ncertificate\nkernel\nbbr' ]] ||
      fail 'menu routed to the wrong actions'
    clear_calls
    fixture_mode=""
    for number in 8 9 10 11 12; do
      run_ok "$number"
      expect has '请先通过菜单 1 或 2 完成安装' "$STATE_DIR/menu.log"
    done
    reject test -s "$calls"
    run_ok 13
    run_ok 14
    [[ $(cat "$calls") == $'kernel\nbbr' ]] || fail 'host action was blocked by install mode'
  ) || fail 'shifted menu dispatch check failed'

  (
    clear_calls
    # Run the original handlers for guard checks with host operations intercepted.
    apt_update() { echo 'unexpected apt update' >>"$calls"; return 1; }
    rm() { echo 'unexpected file removal' >>"$calls"; return 1; }
    systemctl() { echo 'unexpected service change' >>"$calls"; return 1; }
    use_archive_sources() { echo 'unexpected package source change' >>"$calls"; return 1; }
    install_caddy() { echo 'unexpected Caddy install' >>"$calls"; return 1; }
    install_mihomo() { echo "mihomo version $1" >>"$calls"; }
    check_mihomo_config() { return 1; }
    MIHOMO_CONF="$STATE_DIR/mihomo.yaml"
    touch "$MIHOMO_CONF"
    fixture_mode=ss
    run_fail $'9\n1.2.3'
    expect has 'mihomo version 1.2.3' "$calls"
    expect has '再选一次 9' "$STATE_DIR/menu.log"
    clear_calls
    run_fail 10
    expect has '没有这一项' "$STATE_DIR/menu.log"
    run_fail 11
    expect has '没有这一项' "$STATE_DIR/menu.log"
    run_fail 12
    expect has '没有这一项' "$STATE_DIR/menu.log"
    fixture_os=ubuntu
    run_fail 13
    expect grep -Eq '13\..*更新 Linux 内核（仅 Debian）' "$STATE_DIR/menu.log"
    expect has '更新 Linux 内核仅支持 Debian' "$STATE_DIR/menu.log"
    reject test -s "$calls"
  ) || fail 'shifted menu guard check failed'
  config_unchanged
  printf 'PASS %s AC-06 menu labels, navigation, shifted dispatch and guards, and Compose validation by %s\n' "$entry" "${validator:-fixture}"

  reset webview-status
  install_reader 1.2.1
  run_ok 7
  reject has 'WebView：' "$STATE_DIR/menu.log"
  echo stale >"$STATE_DIR/webview-version"
  run_ok 7
  reject has 'WebView：' "$STATE_DIR/menu.log"
  install_webview
  echo stale >"$STATE_DIR/webview-version"
  run_ok 7
  expect grep -Eq 'WebView：.*运行中.*1\.0\.0' "$STATE_DIR/menu.log"
  sed -i 's/ true healthy / false exited /' "$STATE_DIR/webview.container"
  run_ok 7
  expect grep -Eq 'WebView：.*exited.*1\.0\.0' "$STATE_DIR/menu.log"
  rm "$STATE_DIR/webview.container"
  run_ok 7
  reject has 'WebView：' "$STATE_DIR/menu.log"
  fixture_mode=ss
  run_ok 7
  expect has 'Shadowsocks 2022' "$STATE_DIR/menu.log"
  reject has 'WebView：' "$STATE_DIR/menu.log"
  printf 'PASS %s AC-07 running and stopped WebView, absent container with stale state, and Shadowsocks status\n' "$entry"
done
