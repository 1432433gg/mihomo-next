# Sourced by optional-webview-install.sh. All host and Compose actions are simulated.
baseline_refusal() {
  local before after
  before=$(fingerprint)
  run_fail "$1"
  after=$(fingerprint)
  [[ $before == "$after" && ! -s $calls && ! -s $downloads ]] || fail 'legacy mutation'
  has '1.3.0 起创建' "$root/output"
  has '请先备份' "$root/output"
  has '重新安装所需服务' "$root/output"
  if has '重装系统' "$root/output"; then fail 'OS reinstall prompt'; fi
  echo "PASS $entry $name refused menu ${1:0:1}, files/volume/credentials unchanged, zero host or service changes"
}

reset prior-reader
run_ok $'3\nexample.invalid\n443'
echo persistent >"$STATE_DIR/reader-data"
sed -i '/^DEPLOYMENT_FORMAT=/d; /^WEBVIEW_TAG=/d' "$INFO_FILE"
rm "$REMOTE_FILE" "$STATE_DIR/reader/.reader.env" "$STATE_DIR/reader/.remote.env"
# Reproduce the plain 1.2.3 layout even with a shallow checkout.
cat >"$COMPOSE_FILE" <<'YAML'
services:
  reader:
    image: ghcr.io/1432433gg/reader-next:latest
    container_name: reader-next
    restart: unless-stopped
    ports:
      - 127.0.0.1:8080:8080
    volumes:
      - reader-data:/app/storage
    env_file:
      - reader.env
    logging:
      driver: none
volumes:
  reader-data:
YAML
echo digest >"$STATE_DIR/reader/.applied-env"
baseline_refusal $'4\n6\n3'
propose_remote
baseline_refusal $'4\n6\n3\n1'
baseline_refusal $'4\n5\n1.3.0'
baseline_refusal 3
[[ ! -e $STATE_DIR/reader/.remote.env && ! -e $STATE_DIR/reader/.reader.env ]]
sed -E 's/\x1B\[[0-9;]*[mK]//g' "$root/output" | head -2
reset prior-ss
run_ok $'2\n15000'
sed -i '/^DEPLOYMENT_FORMAT=/d; /^WEBVIEW_TAG=/d' "$INFO_FILE"
baseline_refusal 2
baseline_refusal $'4\n1'
head -10 "$INFO_FILE" >"$root/ten"
cp "$root/ten" "$INFO_FILE"
baseline_refusal $'6\n1'
reset prior-combined
run_ok $'2\n15000'
run_ok $'3\nexample.invalid\n443'
sed -i '/^DEPLOYMENT_FORMAT=/d' "$INFO_FILE"
baseline_refusal 3
mkdir -p "$WEBVIEW_DIR"
echo 1.1.2 >"$VERSION_FILE"
baseline_refusal $'4\n9\n1'
reset ambiguous
mkdir -p "$STATE_DIR/reader"
echo marker >"$READER_ENV"
baseline_refusal $'4\n1\n1\n'
baseline_refusal $'2\n15000'
echo 'DEPLOYMENT_FORMAT=1.3.0' >"$INFO_FILE"
baseline_refusal 1
reset damaged
run_ok $'3\nexample.invalid\n443'
cp "$INFO_FILE" "$root/good"
for damage in 's/FORMAT=1.3.0/FORMAT=1.2.3/' '/^WEBVIEW_TAG=/d' 's/PORT=443/PORT=99999/'; do
  sed "$damage" "$root/good" >"$INFO_FILE"
  baseline_refusal 3
done
cp "$root/good" "$INFO_FILE"
echo invalid >"$STATE_DIR/reader/.remote.env"
baseline_refusal 3
rm "$STATE_DIR/reader/.remote.env"
propose_remote
baseline_refusal $'4\n6\n3\n1'
baseline_refusal 3
rm "$INFO_FILE"
baseline_refusal $'4\n1\n2\n'
reset supported-reader
run_ok $'3\nexample.invalid\n443'
has 'DEPLOYMENT_FORMAT=1.3.0' "$INFO_FILE"
echo fixture >"$STATE_DIR/reader-data"
echo 'CUSTOM=kept' >>"$READER_ENV"
propose_remote
cp "$REMOTE_FILE" "$root/pending"
run_ok 5
run_ok $'4\n5\n1.3.0'
run_ok 3
cmp "$REMOTE_FILE" "$root/pending"
cmp "$STATE_DIR/reader/.remote.env" "$repo/reader/webview.env"
has 'CUSTOM=kept' "$READER_ENV"
has fixture "$STATE_DIR/reader-data"
sync_page 3 成功
has 连接正常 "$root/output"
cp "$repo/reader/webview.env" "$REMOTE_FILE"
sync_page 3 成功
has 未对接 "$root/output"
[[ ! -e $WEBVIEW_DIR ]]
echo "PASS $entry baseline Reader-only reopen, update, reinstall, pending override, pair and clear"

# Preserve exact service generations across equivalent edits, including CRLF,
# blank lines, reordered assignments and a missing final newline.
no_change() {
  local page=$1
  cp "$STATE_DIR/reader.container" "$root/reader-identity"
  cp "$STATE_DIR/webview.container" "$root/web-identity"
  sync_page "$page" 成功
  if has 配置已变更 "$root/output" || has 'compose ' "$calls"; then fail 'formatting applied'; fi
  cmp "$STATE_DIR/reader.container" "$root/reader-identity"
  cmp "$STATE_DIR/webview.container" "$root/web-identity"
  echo "PASS $entry page $page equivalent, Reader generation $(<"$STATE_DIR/reader.count"), WebView generation $(<"$STATE_DIR/webview.count"), no warning, zero restart/recreate"
}
run_ok $'4\n6\n1\n2.0.0'
printf '\n# local note\n' >>"$TOKEN_FILE"
no_change 4
printf '# listener\r\nWEBVIEW_PORT=8050\r\n\r\nWEBVIEW_BIND=127.0.0.1' >"$BIND_FILE"
no_change 4
printf '# remote note\r\nWEBVIEW_INTERACTIVE_TOKEN=\r\nREMOTE_WEBVIEW_URL=' >"$REMOTE_FILE"
no_change 3
echo 'WEBVIEW_INTERACTIVE_TOKEN=bad' >>"$TOKEN_FILE"
sync_page 4 失败
has 配置已变更 "$root/output"
if has 'compose ' "$calls"; then fail invalid; fi
cp "$WEBVIEW_DIR/.token.env" "$TOKEN_FILE"
printf '\n# just a comment\n' >>"$TOKEN_FILE"
sed -i 's/8050/18050/' "$BIND_FILE"
sync_page 4 成功
if has 'compose ' "$calls"; then fail 'dormant listener restarted a service'; fi
propose_remote
cp "$REMOTE_FILE" "$root/pending"
rotate
sync_page 4 成功
has 'force-recreate webview' "$calls"
has 'force-recreate reader' "$calls"
cmp "$REMOTE_FILE" "$root/pending"
cmp "$TOKEN_FILE" "$WEBVIEW_DIR/.token.env"
echo "PASS $entry real key change updates both local services and preserves pending remote edit"

# Run the real page and transaction under normal Bash settings. The fixture
# delivers a complete-looking HTTP 200 before returning the transport status.
(
  probe_request() {
    local n body='{"version":2,"edition":"full","timeout_ms":4000}'
    if [[ $1 == "$LOCAL_URL" ]]; then
      echo probe-local >>"$calls"
      printf '{"version":2,"edition":"lite","timeout_ms":4000}\n200'
      return 0
    fi
    [[ $2 == "$remote_secret" ]] || return 1
    n=$(<"$root/probe-count")
    ((n+=1))
    echo "$n" >"$root/probe-count"
    echo "probe-remote-$n" >>"$calls"
    if [[ $n == "$at" && $fault == nan ]]; then body='{"version":2,"edition":"full","timeout_ms":4000,"x":NaN}'; fi
    printf '%s\n200' "$body"
    if [[ $n == "$at" && $fault != nan ]]; then return "$fault"; fi
    return 0
  }
  normal_page() {
    : >"$calls"
    echo 0 >"$root/probe-count"
    (
      trap - ERR
      set +e +u +E
      set +o pipefail
      menu <<<"$1"
    ) >"$root/output" 2>&1 || fail 'default shell page'
  }
  for fault in 18 28 nan; do
    for at in 1 2; do
      propose_remote
      cp "$STATE_DIR/reader/.remote.env" "$root/prior-pair"
      cp "$COMPOSE_FILE" "$root/prior-compose"
      cp "$STATE_DIR/webview.container" "$root/unchanged-local"
      normal_page $'4\n6\n3\n1\n0\n0'
      has 同步失败 "$root/output"
      if has '同步成功' "$root/output" || has 'compose stop webview' "$calls"; then fail 'committed failed switch'; fi
      cmp "$root/prior-pair" "$STATE_DIR/reader/.remote.env"
      cmp "$root/prior-compose" "$COMPOSE_FILE"
      cmp "$root/pending" "$REMOTE_FILE"
      cmp "$root/unchanged-local" "$STATE_DIR/webview.container"
      has ' true healthy ' "$STATE_DIR/webview.container"
      has 配置已变更 "$root/output"
      [[ $(grep -c 'compose up .*reader' "$calls" || :) == "$((2*(at-1)))" ]]
      echo "PASS $entry default shell fault=$fault probe=$at pending preserved, Lite running: $(paste -sd, "$calls")"
      at=0
      normal_page $'4\n6\n3\n1\n0\n0'
      has 同步成功 "$root/output"
      has ' false exited ' "$STATE_DIR/webview.container"
      cmp "$REMOTE_FILE" "$STATE_DIR/reader/.remote.env"
      echo "PASS $entry retry: $(paste -sd, "$calls")"
      at=1
      normal_page $'4\n6\n3\n0\n0'
      has 未知 "$root/output"
      has 连接失败 "$root/output"
      if has 连接正常 "$root/output" || has 'compose ' "$calls"; then fail 'failed view'; fi
      echo "PASS $entry fault=$fault view unknown and failed, zero service changes"
      at=0
      printf '\n# full peer\n' >>"$REMOTE_FILE"
      no_change 3
      cp "$repo/reader/webview.env" "$REMOTE_FILE"
      normal_page $'4\n6\n3\n1\n0\n0'
      has 同步成功 "$root/output"
      has ' true healthy ' "$STATE_DIR/webview.container"
    done
  done
)
SCRIPT_DIR=$repo
