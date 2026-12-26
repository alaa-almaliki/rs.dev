#!/bin/bash
# Runs the real nginx, as this user, on spare ports.
. "$(dirname "$0")/lib.sh"
real_nginx=/opt/homebrew/bin/nginx
node="$(command -v node)" || { echo "node is needed for this test"; exit 1; }
sandbox
rsdev_load common state launchd network nginx
read -r RSDEV_HTTP_PORT RSDEV_HTTPS_PORT app_port <<< "$("$node" -e '
  const s=[1,2,3].map(()=>require("net").createServer().listen(0,"127.0.0.1"));
  setTimeout(()=>{console.log(s.map(x=>x.address().port).join(" "));process.exit()},50)')"
RSDEV_ADDRESS=127.0.0.1
mkdir -p "$RSDEV_VAR/apps" "$RSDEV_PLISTS"
printf 'INDEX=0\nSERVER_PORT=%s\n' "$app_port" > "$RSDEV_VAR/apps/demo"
touch "$STUB_STATE/job.dev.rs.nginx"

cert_default; cert_issue demo; nginx_render; : > "$STUB_LOG"
vhost_add demo >/dev/null
assert_contains "vhost_add reloads nginx" "-s reload" "$(cat "$STUB_LOG")"
: > "$STUB_LOG"; vhost_add demo
assert_lacks "an unchanged vhost doesn't" "sudo" "$(cat "$STUB_LOG")"

"$real_nginx" -c "$RSDEV_NGINX_CONF" -g 'daemon off;' > "$SANDBOX/nginx.out" 2>&1 & nginx_pid=$!
trap 'kill $nginx_pid ${app_pid:-} 2>/dev/null; rm -rf "${SANDBOX:?}"' EXIT
start_app() {
  "$node" -e '
    const s = require("http").createServer((q, r) => {
      if (q.url === "/502") { r.writeHead(502); return r.end("app 502 body"); }
      if (q.url === "/503") { r.writeHead(503); return r.end("app 503 body"); }
      r.end(JSON.stringify(q.headers));
    });
    s.on("upgrade", (q, c) => c.end("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"));
    s.listen(process.argv[1], "127.0.0.1")' "$app_port" & app_pid=$!
  wait_for 5 nc -z 127.0.0.1 "$app_port"
}
wait_for 5 nc -z 127.0.0.1 "$RSDEV_HTTPS_PORT" || cat "$SANDBOX/nginx.out"
get() { # <path> <curl args...>; prints: status content-type, then the body
  local path="$1"; shift
  curl -sk -m 5 --resolve "demo.rs.test:$RSDEV_HTTPS_PORT:127.0.0.1" -o "$SANDBOX/body" -w '%{http_code} %{content_type}' "$@" "https://demo.rs.test:$RSDEV_HTTPS_PORT$path"
}
body() { cat "$SANDBOX/body"; }

assert_eq "stopped, HTML" "503 text/html" "$(get / -H 'Accept: text/html,*/*' | cut -d';' -f1)"
assert_contains "says Rebuilding" "Rebuilding" "$(body)"
assert_contains "points to the logs" "rsdev logs demo" "$(body)"
assert_eq "page has no external files" "" "$(grep -Eo '(src|href)="?http[^ ]*' "$SANDBOX/body")"
assert_eq "stopped, JSON" "503 text/plain" "$(get / -H 'Accept: application/json' | cut -d';' -f1)"
assert_lacks "JSON gets no HTML" "<" "$(body)"
assert_eq "stopped, Inertia" "503 text/plain" "$(get / -H 'Accept: text/html, application/xhtml+xml' -H 'X-Inertia: true' | cut -d';' -f1)"
assert_lacks "Inertia gets no HTML" "<" "$(body)"
assert_eq "stopped, POST" "503 text/plain" "$(get / -X POST -d a=1 -H 'Accept: text/html' | cut -d';' -f1)"
assert_lacks "POST gets no HTML" "<" "$(body)"

start_app
assert_eq "running" 200 "$(get / | cut -d' ' -f1)"
assert_contains "app sees https" '"x-forwarded-proto":"https"' "$(body)"
assert_contains "app sees the host" '"host":"demo.rs.test' "$(body)"
assert_contains "app sees the port" '"x-forwarded-port":"443"' "$(body)"
assert_eq "app's own 502" "502" "$(get /502 -H 'Accept: text/html' | cut -d' ' -f1)"
assert_eq "passes through" "app 502 body" "$(body)"
assert_eq "app's own 503" "503" "$(get /503 -H 'Accept: text/html' | cut -d' ' -f1)"
assert_eq "passes through too" "app 503 body" "$(body)"
assert_eq "WebSocket" 101 "$(get / --http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' | cut -d' ' -f1)"
assert_eq "HTTP goes to HTTPS" "301 https://demo.rs.test/a?b=1" "$(curl -s -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' -H 'Host: demo.rs.test' "http://127.0.0.1:$RSDEV_HTTP_PORT/a?b=1")"
assert_eq "unknown host" 404 "$(curl -sk -m 5 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$RSDEV_HTTPS_PORT/")"

old="$(cat "$RSDEV_SITES/demo.conf")"; sed -i '' 's/^SERVER_PORT=.*/SERVER_PORT=1/' "$RSDEV_VAR/apps/demo"
touch "$STUB_STATE/nginx-bad"; : > "$STUB_LOG"
assert_fail "a rejected vhost fails" vhost_add demo
assert_eq "and the old one is restored" "$old" "$(cat "$RSDEV_SITES/demo.conf")"
assert_lacks "without a reload" "-s reload" "$(cat "$STUB_LOG")"
rm "$STUB_STATE/nginx-bad"
vhost_remove demo >/dev/null
assert_fail "vhost_remove" test -e "$RSDEV_SITES/demo.conf"
: > "$STUB_LOG"; vhost_remove demo
assert_lacks "removing twice does nothing" "sudo" "$(cat "$STUB_LOG")"
report
