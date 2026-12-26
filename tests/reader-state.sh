# Minimal applied Reader state for isolated proxy and Caddy tests.
# Only call inside a disposable fixture root.
fixture_reader_state() {
  [[ $STATE_DIR == "$root/"* ]] || return 1
  mkdir -p "$STATE_DIR/reader"
  cp "$repo/reader/reader.env" "$READER_ENV"
  cp "$READER_ENV" "$STATE_DIR/reader/.reader.env"
  cp "$repo/reader/webview.env" "$REMOTE_FILE"
  cp "$REMOTE_FILE" "$STATE_DIR/reader/.remote.env"
  echo fixture >"$COMPOSE_FILE"
}
