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
