#!/usr/bin/env bash
# Run only on an empty disposable Actions VM. Intentionally restart Docker.
set -Eeuo pipefail
[[ ${VERIFY_WEBVIEW_LIVE:-} == 1 && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]] || {
  echo 'SKIP requires an explicitly enabled disposable GitHub-hosted runner'
  exit 77
}
repo=$(cd "$(dirname "$0")/.." && pwd)
source "$repo/install.sh"
umask 077
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
trap 'echo "FAIL live WebView at line $LINENO" >&2' ERR
[[ -z $(docker ps -aq) && -z $(docker volume ls -q) ]]
if docker network inspect "$RENDER_NET" >/dev/null 2>&1; then exit 1; fi
STATE_DIR=$root/host
state_paths
mkdir "$STATE_DIR"
load_info
# This host only exercises Docker. Never configure ingress or system packages.
deploy_projects webview 2.0.0-lite
load_info
read_pair "$STATE_DIR"
check_host() {
  printf 'x-webview-interactive-token: %s\n' "$2" |
    curl -q -fsS --noproxy '*' --max-time 5 -H @- -X POST "http://$1/capabilities" 2>/dev/null |
      jq -e '.version==2 and .edition=="lite"' >/dev/null
}
mapping() { docker port webview-next 8050/tcp; }
[[ $(mapping) == 127.0.0.1:8050 ]]
check_host "$(mapping)" "$local_key"
echo "PASS authenticated standalone Lite $(mapping)"
old_key=$local_key
printf 'WEBVIEW_BIND=127.0.0.2\nWEBVIEW_PORT=18050\n' >"$BIND_FILE"
printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$TOKEN_FILE"
deploy_projects local
read_pair "$STATE_DIR"
[[ $(mapping) == 127.0.0.2:18050 ]]
check_host "$(mapping)" "$local_key"
if check_host 127.0.0.1:8050 "$old_key" || check_host "$(mapping)" "$old_key"; then exit 1; fi
echo "PASS replacement $(mapping) old binding and credential rejected"
restart_engine() {
  if [[ ${1:-} == cold ]]; then
    sudo systemctl stop docker.service docker.socket
    sudo systemctl stop containerd.service
    sudo systemctl start containerd.service docker.service
    echo 'Simulated boot: cold start of containerd and Docker'
  else
    sudo systemctl restart docker
  fi
  for i in {1..60}; do
    if docker info >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  return 1
}
check_service() {
  local details
  details=$(docker inspect -f '{{.Config.Image}} {{.Image}}' "$1-next")
  service_matches "$1" "$details" "$2"
}
restart_engine
check_service webview true
check_host "$(mapping)" "$local_key"
echo "PASS daemon restart standalone"
DOMAIN=example.invalid READER_PUBLIC_PORT=443 READER_VERSION=1.3.0
deploy_reader 1.3.0 save-info 1
load_info
[[ -z $(docker port webview-next) && $(docker port reader-next 8080/tcp) == 127.0.0.1:8080 ]]
if check_host 127.0.0.2:18050 "$local_key"; then exit 1; fi
docker exec reader-next touch /app/storage/sentinel
check_target() {
  read_pair "$STATE_DIR"
  [[ $(probe_pair "$endpoint" "$effective_key") == "$1" ]]
  docker inspect -f '{{json .Config.Env}}' reader-next | python3 -IB -c '
import json, sys
env=json.load(sys.stdin)
data=[line for line in open(sys.argv[1]).read().splitlines() if line.strip() and not line.lstrip().startswith("#")]
assert any(line.startswith("WEBVIEW_INTERACTIVE_TOKEN=") for line in data)
assert all(line in env for line in data)
if len(data)==1: assert "REMOTE_WEBVIEW_URL=http://webview:8050" in env' "$2"
  docker exec reader-next test -f /app/storage/sentinel
}
check_target lite "$TOKEN_FILE"
live_noop() {
  local before after
  before=$(docker inspect -f '{{.Id}} {{.RestartCount}} {{.State.StartedAt}}' reader-next webview-next)
  pair_page "$1" <<<$'1\n0' >"$root/view"
  grep -q 同步成功 "$root/view"
  if grep -q 配置已变更 "$root/view"; then exit 1; fi
  after=$(docker inspect -f '{{.Id}} {{.RestartCount}} {{.State.StartedAt}}' reader-next webview-next)
  [[ $before == "$after" ]]
  echo "PASS $1 comments and formatting, identical IDs, restart counts and start times (Reader, WebView)"
  echo "$after"
}
printf '\n# key note\n' >>"$TOKEN_FILE"
printf '# local\r\nWEBVIEW_PORT=18050\r\nWEBVIEW_BIND=127.0.0.2' >"$BIND_FILE"
live_noop local
echo 'PASS local Lite with Reader 1.3.0, external port removed'
printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$root/peer.env"
docker run -d --name peer --network "$RENDER_NET" --env-file "$root/peer.env" \
  --init --shm-size=256m --security-opt "seccomp=$PROFILE_FILE" --log-driver none \
  "$WEBVIEW_IMAGE:2.0.0-full" >/dev/null
{ echo REMOTE_WEBVIEW_URL=http://peer:8050; cat "$root/peer.env"; } >"$REMOTE_FILE"
for i in {1..30}; do
  if docker exec peer node -e 'fetch("http://127.0.0.1:8050/health").then(r=>process.exit(r.ok?0:1))' 2>/dev/null; then break; fi
  sleep 1
done
cp "$REMOTE_FILE" "$root/valid"
sed -i 's/TOKEN=/TOKEN=wrong/' "$REMOTE_FILE"
if deploy_projects remote; then exit 1; fi
check_target lite "$TOKEN_FILE"
check_service webview true
echo 'PASS healthy Full peer with bad key rejected before switching'
cp "$root/valid" "$REMOTE_FILE"
deploy_projects remote
check_target full "$REMOTE_FILE"
printf '\n# override note\n' >>"$REMOTE_FILE"
live_noop remote
check_service webview false
echo 'PASS remote Full authenticated, local Lite stopped'
docker stop peer >/dev/null
if probe_pair "$endpoint" "$effective_key"; then exit 1; fi
deploy_reader 1.3.0 save-info 1
deploy_projects webview 2.0.0-full save-info 1
load_info
check_service webview false
[[ $(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' webview-next) == no ]]
restart_engine cold
check_service reader true
check_service webview false
docker inspect -f '{{json .Config.Env}}' reader-next | grep -Fq 'REMOTE_WEBVIEW_URL=http://peer:8050'
echo 'PASS outage, Reader reinstall, edition switch and daemon restart without fallback'
deploy_projects webview 2.0.0-lite save-info 1
load_info
printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$TOKEN_FILE"
deploy_projects local
check_service webview false
cp "$repo/reader/webview.env" "$REMOTE_FILE"
deploy_projects remote
check_target lite "$TOKEN_FILE"
restart_engine cold
check_service reader true
check_service webview true
check_target lite "$TOKEN_FILE"
docker volume inspect -f '{{.Name}}' reader-next_reader-data
echo 'PASS return to Lite, rotated key, daemon restart and volume sentinel'
