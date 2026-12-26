#!/bin/bash
# Live check that rs.dev's address, DNS and HTTPS work beside Harbor.
#   up     install the address, DNS and nginx (asks for sudo)
#   serve  run the test site in the foreground
#   check  test everything that doesn't need a browser
#   bump   change the page's live text
#   down   remove everything and compare with how the Mac was before
#   snapshot  print the system files and addresses, to compare before and after
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
HOST=probe.rs.test
HARBOR_HOST="${HARBOR_HOST:-drahem.test}"
HARBOR_BIN="${HARBOR_BIN:-/Users/alaa/harbor/bin/harbor}"
PROBE="$ROOT/var/probe"
BEFORE="$PROBE/before.txt"
DAEMONS=/Library/LaunchDaemons
AGENTS="$HOME/Library/LaunchAgents"
GUI="gui/$(id -u)"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

render() { # <template> <out>, replacing {{KEY}} with $KEY
  local text key
  text="$(cat "$ROOT/templates/$1")"
  while [[ "$text" =~ \{\{([A-Z_]+)\}\} ]]; do
    key="${BASH_REMATCH[1]}"
    text="${text//"{{$key}}"/${!key}}"
  done
  printf '%s\n' "$text" > "$2"
}

snapshot() {
  echo "# addresses"; ifconfig lo0 | grep 'inet '
  local d f
  for d in /etc/resolver "$DAEMONS" "$AGENTS"; do echo "# $d"; ls "$d"; done
  echo "# Harbor's files"
  for f in /etc/resolver/test "$DAEMONS"/com.harbor.* "$AGENTS"/com.harbor.*; do
    if [ -f "$f" ]; then shasum "$f"; fi
  done
}

wait_for() { # <seconds> <command...>
  local n="$1"; shift
  while ! "$@" >/dev/null 2>&1; do
    n=$((n - 1)); [ "$n" -gt 0 ] || return 1
    sleep 1
  done
}

has_alias() { [[ "$(ifconfig lo0)" == *"inet 127.0.0.2 "* ]]; }

load_daemon() { # <label> <plist>
  sudo install -o root -g wheel -m 644 "$2" "$DAEMONS/$1.plist"
  sudo launchctl bootout "system/$1" >/dev/null 2>&1 || true
  wait_for 10 sudo launchctl bootstrap system "$DAEMONS/$1.plist" || die "launchd would not load $1"
}

cmd_render() {
  mkdir -p "$PROBE/plists" "$ROOT"/etc/nginx/sites "$ROOT"/etc/dnsmasq "$ROOT"/certs "$ROOT"/var/log "$ROOT"/var/run
  ( umask 077
    mkcert -cert-file "$ROOT/certs/_default.pem" -key-file "$ROOT/certs/_default-key.pem" rs.test
    mkcert -cert-file "$ROOT/certs/probe.pem" -key-file "$ROOT/certs/probe-key.pem" "$HOST" "*.$HOST"
  ) >/dev/null 2>&1 || die "mkcert could not issue certificates"

  # shellcheck disable=SC2034  # read by render through ${!key}
  { USER="$(id -un)"; GROUP=staff; RUN="$ROOT/var/run"; LOG_DIR="$ROOT/var/log"; SITES="$ROOT/etc/nginx/sites"
    BREW_PREFIX="$(brew --prefix)"; CERT="$ROOT/certs/_default.pem"; CERT_KEY="$ROOT/certs/_default-key.pem"
    DNS_PORT=5356; ADDRESS=127.0.0.2; HTTP_PORT=80; HTTPS_PORT=443; NGINX_BIN="$(command -v nginx)"; NGINX_CONF="$ROOT/etc/nginx/nginx.conf"
    DNSMASQ_BIN="$(command -v dnsmasq)"; DNSMASQ_CONF="$ROOT/etc/dnsmasq/rsdev.conf"; }
  # Created here so they belong to the user, not to nginx's root process.
  touch "$LOG_DIR"/{nginx-error,nginx-access,nginx,dnsmasq}.log
  render nginx/nginx.conf.tmpl "$NGINX_CONF"
  render dnsmasq/rsdev.conf.tmpl "$DNSMASQ_CONF"
  LABEL=dev.rs.loopback;                             render launchd/loopback.plist.tmpl "$PROBE/plists/$LABEL.plist"
  LABEL=dev.rs.nginx;   LOG="$LOG_DIR/nginx.log";    render launchd/nginx.plist.tmpl "$PROBE/plists/$LABEL.plist"
  LABEL=dev.rs.dnsmasq
  # shellcheck disable=SC2034
  LOG="$LOG_DIR/dnsmasq.log";  render launchd/dnsmasq.plist.tmpl "$PROBE/plists/$LABEL.plist"
  cat > "$SITES/probe.conf" <<CONF
server {
    listen 127.0.0.2:443 ssl;
    http2 on;
    server_name $HOST;
    ssl_certificate $ROOT/certs/probe.pem;
    ssl_certificate_key $ROOT/certs/probe-key.pem;
    location / { proxy_pass http://127.0.0.1:30100; }
}
CONF
}

cmd_up() {
  if [ ! -f "$BEFORE" ]; then
    [ ! -e "$DAEMONS/dev.rs.nginx.plist" ] || die "rs.dev is already set up. Run: rsdev teardown"
    mkdir -p "$PROBE"; snapshot > "$BEFORE"
  fi
  cmd_render
  say "sudo: add the address 127.0.0.2, now and at every startup"
  load_daemon dev.rs.loopback "$PROBE/plists/dev.rs.loopback.plist"
  wait_for 10 has_alias || die "127.0.0.2 did not appear"

  say "starting DNS for rs.test (no sudo)"
  mkdir -p "$AGENTS"; cp "$PROBE/plists/dev.rs.dnsmasq.plist" "$AGENTS/"
  launchctl bootout "$GUI/dev.rs.dnsmasq" >/dev/null 2>&1 || true
  wait_for 10 launchctl bootstrap "$GUI" "$AGENTS/dev.rs.dnsmasq.plist" || die "launchd would not load dnsmasq"

  say "sudo: write /etc/resolver/rs.test, so macOS asks rs.dev about rs.test names"
  sudo mkdir -p /etc/resolver
  printf 'nameserver 127.0.0.1\nport 5356\n' | sudo tee /etc/resolver/rs.test >/dev/null

  say "sudo: check and start nginx on 127.0.0.2, ports 80 and 443"
  sudo "$(command -v nginx)" -t -c "$ROOT/etc/nginx/nginx.conf"
  load_daemon dev.rs.nginx "$PROBE/plists/dev.rs.nginx.plist"
  say "installed. Next: ./test/network/probe.sh serve"
}

cmd_serve() {
  [ -f "$ROOT/certs/probe.pem" ] || die "run 'up' first"
  mkdir -p "$PROBE/site"; cp "$ROOT"/test/network/site/* "$PROBE/site/"
  cd "$PROBE/site"
  npm install --no-audit --no-fund --silent
  export PROBE_HOST="$HOST" PROBE_KEY="$ROOT/certs/probe-key.pem" PROBE_CERT="$ROOT/certs/probe.pem"
  local server
  node server.mjs & server=$!
  # shellcheck disable=SC2064  # expand now: $server is local
  trap "kill $server 2>/dev/null || true" EXIT
  node node_modules/vite/bin/vite.js --host "$HOST" --port 30101 --strictPort
}

cmd_bump() {
  [ -f "$PROBE/site/main.js" ] || die "run 'serve' first"
  sed -i '' "s/^const version = .*/const version = 'changed at $(date +%H:%M:%S)';/" "$PROBE/site/main.js"
  head -1 "$PROBE/site/main.js"
}

FAILED=0
expect() { # <description> <expected> <actual>
  if [ "$2" = "$3" ]; then printf 'pass  %s\n' "$1"
  else printf 'FAIL  %s\n      expected: %s\n      actual:   %s\n' "$1" "$2" "$3"; FAILED=1; fi
}
address_of() { dscacheutil -q host -a name "$1" | awk '/^ip_address:/ {print $2}' | sort -u | tr '\n' ' ' | sed 's/ $//'; }
status_of() { curl -sS -o /dev/null -m 10 -w '%{http_code}' "$@" 2>&1 || true; }
reachable() { # <address> <port>
  local rc=0
  curl -sk -o /dev/null -m 2 --resolve "$HOST:$2:$1" "https://$HOST:$2/" || rc=$?
  case "$rc" in 7|28) echo no ;; *) echo "yes (curl exit $rc)" ;; esac
}
listeners() { # addresses other than loopback on rs.dev's own ports
  netstat -an | awk '($1 ~ /^tcp/ && $NF == "LISTEN") || $1 ~ /^udp/ {print $4}' \
    | grep -E '\.(80|443|5356|30100|30101)$' | grep -vE '^127\.0\.0\.[12]\.' | sort -u | tr '\n' ' ' || true
}

cmd_check() {
  local lan port ip open rc=0
  expect "address 127.0.0.2 exists"                yes "$(if has_alias; then echo yes; else echo no; fi)"
  expect "$HOST resolves to rs.dev"                127.0.0.2 "$(address_of "$HOST")"
  expect "$HARBOR_HOST still resolves to Harbor"   127.0.0.1 "$(address_of "$HARBOR_HOST")"
  expect "https://$HOST, trusted certificate"      200 "$(status_of "https://$HOST/")"
  expect "Vite on port 30101, trusted certificate" 200 "$(status_of "https://$HOST:30101/@vite/client")"
  expect "https://$HARBOR_HOST still works"        200 "$(status_of "https://$HARBOR_HOST/")"
  expect "nothing listens beyond loopback"         "" "$(listeners)"
  # Every address except loopback: Wi-Fi, VPN and virtual networks.
  lan="$(ifconfig -a | awk '/inet / && $2 !~ /^127\./ {print $2}')"
  expect "found network addresses to test" yes "$(if [ -n "$lan" ]; then echo yes; else echo no; fi)"
  for port in 443 30101; do
    open=""
    for ip in $lan; do
      if [ "$(reachable "$ip" "$port")" != no ]; then open="$open$ip "; fi
    done
    expect "port $port is closed on every network address" "" "$open"
  done
  "$HARBOR_BIN" doctor >/dev/null 2>&1 || rc=$?
  expect "harbor doctor" 0 "$rc"
  [ "$FAILED" = 0 ] || { echo "Some checks failed."; exit 1; }
  echo "All checks passed."
}

cmd_down() {
  [ -f "$BEFORE" ] || die "nothing to undo: the probe is not installed"
  say "sudo: remove the two startup jobs, the resolver file and 127.0.0.2"
  local label
  for label in dev.rs.nginx dev.rs.loopback; do
    sudo launchctl bootout "system/$label" >/dev/null 2>&1 || true
    sudo rm -f "$DAEMONS/$label.plist"
  done
  sudo rm -f /etc/resolver/rs.test
  if has_alias; then sudo ifconfig lo0 -alias 127.0.0.2; fi
  launchctl bootout "$GUI/dev.rs.dnsmasq" >/dev/null 2>&1 || true
  rm -f "$AGENTS/dev.rs.dnsmasq.plist"
  rm -f "$ROOT/etc/nginx/sites/probe.conf" "$ROOT"/certs/probe*.pem

  local changes
  changes="$(snapshot | diff "$BEFORE" - || true)"
  if [ -n "$changes" ]; then
    printf 'NOT restored. Changes since "up" (other software may have caused some):\n%s\n' "$changes"
    exit 1
  fi
  mv "$BEFORE" "$PROBE/last-baseline.txt"
  echo "baseline restored"
}

case "${1-}" in
  up|serve|check|bump|down|render) "cmd_$1" ;;
  snapshot) snapshot ;;
  *) sed -n '2,8s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac
