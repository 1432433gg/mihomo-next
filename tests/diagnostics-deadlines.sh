#!/usr/bin/env bash
# Exercise menu 8 -> 3 with real deadlines and stalled process fixtures.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
parent=$(cd "${TMPDIR:-/tmp}" && pwd -P)
root=$(mktemp -d "$parent/mihomo-diagnostic.XXXXXX")
trap '[[ $root == "$parent"/mihomo-diagnostic.* && ! -L $root ]] && rm -rf -- "$root"' EXIT
export FIXTURE_STATE=$root
STATE_DIR=$root
INFO_FILE=$root/info.conf
COMPOSE_FILE=$root/docker-compose.yaml
printf 'MODE=reality\nDOMAIN=reader.example.invalid\nPORT=443\n' >"$INFO_FILE"
printf 'WEBVIEW_INTERACTIVE_TOKEN=%064d\n' 1 >"$root/webview-verification.env"
chmod 600 "$root/webview-verification.env"
printf 'services:\n  reader:\n    env_file: webview-verification.env\n  webview:\n    env_file: webview-verification.env\n' >"$COMPOSE_FILE"
mkdir "$root/bin"

cat >"$root/bin/docker" <<'MOCK'
#!/usr/bin/env bash
stall() {
  printf '%s\n' 'fixture-private-docker-detail' >&2
  exec sleep 30
}
case "$1" in
  ps)
    [[ $FIXTURE_STAGE != lookup ]] || stall
    printf '%s\n' 'webview-id False'
    ;;
  inspect)
    if [[ $* == *State.Running* ]]; then
      [[ $FIXTURE_STAGE != state ]] || stall
      printf '%s\n' true
    else
      [[ $FIXTURE_STAGE != runtime ]] || stall
      printf '"%s"\n' "$(<"$FIXTURE_STATE/webview-verification.env")"
    fi
    ;;
  exec)
    if [[ $2 == -i ]]; then cat >/dev/null; fi
    ;;
  compose)
    if [[ $2 == version ]]; then
      [[ $FIXTURE_STAGE != compose-version ]] || stall
      [[ $FIXTURE_STAGE != legacy-config ]] || exit 1
    else
      [[ $FIXTURE_STAGE != config ]] || stall
      file=$FIXTURE_STATE/webview-verification.env
      token=$(<"$file")
      printf 'services:\n'
      for service in reader webview; do
        printf '  %s:\n    environment:\n      WEBVIEW_INTERACTIVE_TOKEN: %s\n' "$service" "${token#*=}"
      done
    fi
    ;;
  *) exit 1 ;;
esac
MOCK

cat >"$root/bin/docker-compose" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' 'fixture-private-docker-detail' >&2
exec sleep 30
MOCK

cat >"$root/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
if [[ $FIXTURE_STAGE == caddy ]]; then exec sleep 30; fi
exit 1
MOCK

chmod +x "$root/bin/"*
export PATH="$root/bin:$PATH"
is_root() { :; }
detect_system() { OS_ID=debian; }
reader_http_ready() { return 0; }

check() {
  local stage=$1 expected=$2 start=$SECONDS
  local result=0
  FIXTURE_STAGE=$stage menu >"$root/output" 2>&1 <<'MENU' || result=$?
8
3
MENU
  if ((SECONDS - start > 9)); then
    printf 'FAIL %s elapsed beyond the diagnostic deadline\n' "$stage" >&2
    return 1
  fi
  grep -Fq "$expected" "$root/output" || { cat "$root/output" >&2; return 1; }
  if [[ $stage == compose-version || $stage == config || $stage == legacy-config ]]; then
    [[ $result == 1 ]]
  else
    [[ $result == 0 ]]
  fi
  if grep -Fq 'fixture-private-docker-detail' "$root/output" ||
     grep -Fq "$(printf '%064d' 1)" "$root/output"; then
    printf 'FAIL %s emitted private output\n' "$stage" >&2
    return 1
  fi
  printf 'PASS diagnostic %s returned on its own in %ss with redaction\n' "$stage" "$((SECONDS-start))"
}

check lookup 'Docker 容器查找超时'
check state 'WebView 容器状态查询超时'
check compose-version 'Docker Compose 验证配置查询超时'
check config 'Docker Compose 验证配置查询超时'
check legacy-config 'Docker Compose 验证配置查询超时'
check runtime '容器验证配置查询超时'
check caddy 'Caddy 状态查询超时'
check ready 'Reader 和 WebView 容器的验证配置一致'
