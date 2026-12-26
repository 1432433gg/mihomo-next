# Sourced inside the v1 / v2 fixture loop.
SCRIPT_DIR=$root/download-only
for option in 1 3; do
  reset "standalone-$option"
  run_ok $'4\n1\n'"$([[ $option == 1 ]] && echo 1 || echo 2)"$'\n'
  requests system/chrony-google.conf webview/webview.env webview/docker-compose.yaml webview/webview-seccomp.json
  for event in install-deps firewall sync; do has "$event" "$calls"; done
  if has docker-install "$calls"; then fail reuse; fi
  has '127.0.0.1:8050:8050' "$WEB_COMPOSE"
  run_ok $'4\n0\n5'
  check_management '更新 Docker' '管理 WebView'
  capture standalone
  run_ok $'4\n2\n4\n0\n0'
  has '127.0.0.1' "$root/output"
  has '8050' "$root/output"
  if grep -Eq 'compose up|compose stop|probe-' "$calls"; then fail 'view changed runtime'; fi
  cp "$TOKEN_FILE" "$root/saved-token"
  echo startup >"$STATE_DIR/fail-reader"
  run_fail "$option"$'\nexample.invalid\n443'
  has '127.0.0.1:8050:8050' "$WEB_COMPOSE"
  [[ ! -e $COMPOSE_FILE && ! -e $STATE_DIR/reader.container ]]
  run_ok "$option"$'\nexample.invalid\n443'
  cmp "$TOKEN_FILE" "$root/saved-token"
  has 'http://webview:8050' "$COMPOSE_FILE"
  if has 'ports:' "$WEB_COMPOSE"; then fail publication; fi
  echo "PASS $entry automatic conversion and recovery option $option"
done
reset remote-only
run_ok $'3\nexample.invalid\n443'
remote_secret=$(openssl rand -hex 32)
propose_remote() {
  printf 'REMOTE_WEBVIEW_URL=http://remote.invalid:8050\nWEBVIEW_INTERACTIVE_TOKEN=%s\n' "$remote_secret" >"$REMOTE_FILE"
}
sync_page() {
  run_ok $'4\n6\n'"$1"$'\n1\n0\n0'
  has "同步$2" "$root/output" || fail "sync $1 $2"
}
run_ok $'4\n6\n3\n0\n0'
has 未对接 "$root/output"
propose_remote
sync_page 3 成功
[[ ! -e $WEBVIEW_DIR ]]
cp "$repo/reader/webview.env" "$REMOTE_FILE"
sync_page 3 成功
has 未对接 "$root/output"
echo "PASS $entry remote-only Reader, pair and clear"
SCRIPT_DIR=$repo

capture_page() {
  # Limit output to the page itself. Omit all values of both sensitive fields.
  sed -E 's/\x1B\[[0-9;]*[mK]//g' "$root/output" |
    sed -n '/^—————— 对接 WebView ——————$/,/^0\.  返回主菜单$/p; /^—————— 查看 WebView ——————$/,/^0\.  返回主菜单$/p' |
    sed -E 's/^(密钥|地址)：.*/\1：[redacted]/'
}

# An already applied remote must not be replaced when it disappears.
propose_remote
sync_page 3 成功
offline=1
run_ok $'4\n6\n1\n2.0.0'
has ' false exited ' "$STATE_DIR/webview.container"
has 'restart: "no"' "$WEB_COMPOSE"
run_ok $'4\n6\n3\n0\n0'
has 连接失败 "$root/output" && has 未知 "$root/output" || fail outage
capture_page
run_ok $'4\n5\n1.3.0'
run_ok $'4\n6\n2\n2.0.0'
has '2.0.0-full-default false exited' "$STATE_DIR/webview.container"
if has 'probe-local' "$calls"; then fail fallback; fi
cmp "$REMOTE_FILE" "$STATE_DIR/reader/.remote.env"
run_ok 5
capture offline
offline=0
cp "$repo/reader/webview.env" "$REMOTE_FILE"
echo startup >"$STATE_DIR/fail-webview"
sync_page 3 失败
has ' false exited ' "$STATE_DIR/webview.container"
has remote.invalid "$STATE_DIR/reader/.remote.env"
sync_page 3 成功
has ' true healthy ' "$STATE_DIR/webview.container"
run_ok $'4\n6\n1\n2.0.0'
has 2.0.0-lite "$VERSION_FILE"
echo "PASS $entry remote-first stopped install, outage, same-version switches, failed return and retry"

# Independent edits. The first switch must probe successfully twice before stop.
propose_remote
rotate() { printf 'WEBVIEW_INTERACTIVE_TOKEN=%s\n' "$(openssl rand -hex 32)" >"$TOKEN_FILE"; }
rotate
cp "$TOKEN_FILE" "$root/pending"
cp "$WEBVIEW_DIR/.token.env" "$root/applied"
run_ok $'4\n6\n3\n0\n0'
has 配置已变更 "$root/output"
has 以下为上次保存的信息 "$root/output"
capture_page
if has probe-remote "$calls"; then fail 'pending key probed'; fi
for reply in 'not-json' '{"version":1,"timeout_ms":300,"edition":"full"}' \
    '{"version":2,"edition":"other","timeout_ms":1}' '{"version":2,"edition":"lite","timeout_ms":120001}' \
    '{"version":2,"edition":"lite","timeout_ms":0}' '{"version":2,"edition":"full","timeout_ms":true}'; do
  sync_page 3 失败
  if has 'compose up' "$calls"; then fail 'bad capability accepted'; fi
done
unset reply
code=302
sync_page 3 失败
unset code
offline=1
sync_page 3 失败
offline=0
for invalid in 'WEBVIEW_INTERACTIVE_TOKEN=' 'REMOTE_WEBVIEW_URL=' \
  'REMOTE_WEBVIEW_URL=http://example.invalid:99999' 'REMOTE_WEBVIEW_URL=https://x.invalid/?q' \
  'REMOTE_WEBVIEW_URL=http://webview:8050' 'REMOTE_WEBVIEW_URL=$(touch bad)'; do
  propose_remote
  if [[ $invalid == WEBVIEW* ]]; then sed -i '2d' "$REMOTE_FILE"; else sed -i '1d' "$REMOTE_FILE"; fi
  echo "$invalid" >>"$REMOTE_FILE"
  sync_page 3 失败
done
propose_remote
echo 'REMOTE_WEBVIEW_URL=' >>"$REMOTE_FILE"
sync_page 3 失败
propose_remote
sed -i 's/TOKEN=/TOKEN=wrong/' "$REMOTE_FILE"
sync_page 3 失败
propose_remote
touch "$root/invalid-config"
sync_page 3 失败
rm "$root/invalid-config"
echo startup >"$STATE_DIR/fail-reader"
sync_page 3 失败
touch "$root/readback-error"
sync_page 3 失败
rm "$root/readback-error"
if has 'compose stop' "$calls"; then fail 'premature stop'; fi
touch "$root/fail-stop"
sync_page 3 失败
rm "$root/fail-stop"
has ' true healthy ' "$STATE_DIR/webview.container"
cmp "$repo/reader/webview.env" "$STATE_DIR/reader/.remote.env"
cmp "$TOKEN_FILE" "$root/pending"
sync_page 3 成功
[[ $(grep -E 'probe-remote|compose stop' "$calls" | head -3 | paste -sd,) == 'probe-remote,probe-remote,compose stop webview' ]]
cmp "$WEBVIEW_DIR/.token.env" "$root/applied"
cp "$STATE_DIR/reader.container" "$root/peer-reader"
cp "$repo/reader/webview.env" "$REMOTE_FILE"
sync_page 4 成功
capture_page
cmp "$STATE_DIR/reader.container" "$root/peer-reader"
cmp "$WEBVIEW_DIR/.token.env" "$root/pending"
has ' false exited ' "$STATE_DIR/webview.container"
has remote.invalid "$STATE_DIR/reader/.remote.env"
sync_page 3 成功
has ' true healthy ' "$STATE_DIR/webview.container"
sync_page 4 成功
if has 'compose up' "$calls"; then fail noop; fi
rotate
sync_page 4 成功
has 'force-recreate webview' "$calls" && has 'force-recreate reader' "$calls" || fail rotation
cmp "$TOKEN_FILE" "$WEBVIEW_DIR/.token.env"
[[ $(stat -c %a "$REMOTE_FILE" "$WEBVIEW_DIR/.token.env" "$TOKEN_FILE" | sort -u) == 600 ]]
run_ok 6
if grep -Eq '密钥|TOKEN' "$root/output"; then fail leak; fi
echo "PASS $entry capabilities, independent pending changes, rollback, rotation and no-op"
for order in first second; do
  reset "ss-$order"
  if [[ $order == first ]]; then
    run_ok $'2\n15000'
    run_ok $'4\n4\n1\n'
  else
    run_ok $'4\n1\n1\n'
    run_ok $'2\n15000'
  fi
  run_ok $'4\n0\n5'
  check_management "${ss_items[@]}" "$mihomo_item" '更新 Docker' '管理 WebView'
  has 'Shadowsocks 2022 + WebView Lite' "$root/output"
  has '127.0.0.1:8050:8050' "$WEB_COMPOSE"
  run_ok $'3\nexample.invalid\n443'
  run_ok $'4\n9\n0\n0'
  has '对接 WebView' "$root/output"
done
echo "PASS $entry SS + standalone both orders, add Reader, WebView row 9"
reset safeguards
run_ok $'4\n1\n1\n'
cp "$WEB_COMPOSE" "$root/original-web"
cp "$TOKEN_FILE" "$root/original-token"
busy=9999
for port in 9999 0 65536 bad; do
  sed -i "s/^WEBVIEW_PORT=.*/WEBVIEW_PORT=$port/" "$BIND_FILE"
  run_ok $'4\n2\n4\n1\n0\n0'
  has 同步失败 "$root/output"
  cmp "$WEB_COMPOSE" "$root/original-web"
done
busy=""
cp "$repo/webview/webview.env" "$BIND_FILE"
wrong_edition=full
run_fail $'4\n2\n1\n2.0.0'
unset wrong_edition
missing=webview/docker-compose.yaml
SCRIPT_DIR=$root/download-only
run_fail $'4\n2\n2\n2.0.0'
missing=""
SCRIPT_DIR=$repo
run_fail $'4\n2\n2\n1.1.2'
cmp "$TOKEN_FILE" "$root/original-token"
cmp "$WEB_COMPOSE" "$root/original-web"
mv "$TOKEN_FILE" "$root/safe"
ln -s "$root/safe" "$TOKEN_FILE"
run_fail $'4\n2\n4\n1'
rm "$TOKEN_FILE"
mv "$root/safe" "$TOKEN_FILE"
echo '1.1.2' >"$VERSION_FILE"
unchanged $'4\n2\n1\n'
echo "PASS $entry invalid and busy ports, labels, missing template, symlink and legacy refusal"

reset recovery-error
run_ok $'4\n1\n1\n'
(
  replace_service() { return 1; }
  run_fail $'4\n2\n2\n2.0.0'
  has '自动恢复未完成' "$root/output"
  [[ -d $(find "$STATE_DIR" -name '.projects.*' -type d -print -quit) ]]
)
echo "PASS $entry incomplete recovery reports private backup"
reset legacy-reader
READER_INSTALL_VERSION=1.2.7
run_ok $'3\nexample.invalid\n443'
unset READER_INSTALL_VERSION
# Simulate a plain pre-1.3 project with no managed override or applied files.
rm "$REMOTE_FILE" "$STATE_DIR/reader/.reader.env" "$STATE_DIR/reader/.remote.env"
sed -i 's/\.reader.env/reader.env/; /^networks:/,$d' "$COMPOSE_FILE"
run_fail $'4\n6\n1\n2.0.0'
has '请先更新 Reader' "$root/output"
[[ ! -f $VERSION_FILE ]]
run_ok $'4\n5\n1.3.0'
run_ok $'4\n6\n1\n2.0.0'
run_fail $'4\n5\n1.2.7'
has 'reader-next:1.3.0' "$COMPOSE_FILE"
echo "PASS $entry older unpaired Reader, pairing guard and upgrade"
(
  for named in x86_64 aarch64; do
    uname() { echo "$named"; }
    OS_RELEASE_FILE="$root/os"
    printf 'ID=debian\nVERSION_ID=10\nVERSION_CODENAME=buster\n' >"$OS_RELEASE_FILE"
    # Reload the production detector without exercising any host changes.
    source "$repo/install.sh"
    OS_RELEASE_FILE="$root/os"
    detect_system
    if [[ $named == x86_64 ]]; then [[ $ARCH == amd64 && $MIHOMO_ARCH == amd64-compatible ]]
    else [[ $ARCH == arm64 && $MIHOMO_ARCH == arm64 ]]; fi
    echo "PASS $entry $named selected $ARCH / $MIHOMO_ARCH"
  done
)
reset kernel
run_ok $'7\n0\n0'
has '安装 Linux Generic' "$root/output"
has '安装 Linux Cloud' "$root/output"
[[ $(grep -c 一键安装脚本 "$root/output") == 2 ]]
