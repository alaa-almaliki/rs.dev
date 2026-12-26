#!/bin/bash
. "$(dirname "$0")/lib.sh"
real_free_ports() { perl -MIO::Socket::INET -e 'my @s = map { IO::Socket::INET->new(Listen=>1, LocalAddr=>"127.0.0.1", LocalPort=>0) } 1..6; print join(" ", map { $_->sockport } @s)'; }
read -r p1 p2 p3 p4 p5 p6 <<< "$(real_free_ports)"
sandbox
rsdev_load common state manifest dotenv toolchain laravel launchd network nginx services db app process
export RSDEV_STOP_WAIT=4
rsdev setup >/dev/null 2>&1
prepare() { # <app> <server port> <vite port>
  fixture_app "$1"; rsdev init "$1" >/dev/null 2>&1
  state_set "$1" SERVER_PORT "$2"; state_set "$1" VITE_PORT "$3"; mkdir -p "$RSDEV_PROJECTS/$1/public"
}
prepare demo "$p1" "$p2"; prepare two "$p3" "$p4"
demo="$RSDEV_PROJECTS/demo"
# Stands in for npm. Notes how it was called, then acts like the process it was asked for.
cat > "$NVM_DIR/versions/node/v22.21.1/bin/npm" <<'N'
#!/bin/bash
listen() { exec perl -MIO::Socket::INET -e 'my $s = IO::Socket::INET->new(Listen=>5, ReuseAddr=>1, LocalAddr=>"127.0.0.1", LocalPort=>$ARGV[0]) or die; while (my $c = $s->accept) { close $c }' "$1"; }
printf '%s\n' "$*" > "$PWD/called.$2"; env > "$PWD/env.$2"
case "$2" in
  dev:server) echo "building"
    if [ -e "$PWD/crash" ]; then echo "error[E0425]: cannot find value"; echo "[nodemon] app crashed - waiting for file changes before starting..."; sleep 300; fi
    if [ -e "$PWD/stubborn" ]; then perl -e 'setpgrp; $SIG{TERM} = "IGNORE"; open(F, ">", "stubborn.pid"); print F $$; close F; sleep 300' & fi
    listen "$(sed -n 's/^SERVER_PORT=//p' "$RSDEV_VAR/apps/$(basename "$PWD")")" ;;
  dev:vite) while [ $# -gt 0 ]; do [ "$1" != --port ] || port="$2"; shift; done; echo x > public/hot; listen "$port" ;;
  *) sleep 300 ;;
esac
N
chmod +x "$NVM_DIR/versions/node/v22.21.1/bin/npm"
jobs_of() { (cd "$STUB_STATE" && find . -name "job.dev.rs.app.$1.*" | sort | sed 's/.*\.//' | tr '\n' ' ' | sed 's/ $//'); }
trap 'for a in demo two; do rsdev down $a; done >/dev/null 2>&1; kill ${bystander:-} 2>/dev/null; rm -rf "${SANDBOX:?}"' EXIT

assert_fail "unknown app" rsdev up nope
echo old > "$demo/public/hot"
out="$(rsdev up demo 2>&1)"; rc=$?
assert_eq "up" 0 "$rc"
assert_contains "prints the URL" "https://demo.rs.test" "$out"
assert_eq "three jobs" "queue server vite" "$(jobs_of demo)"
assert_eq "no job starts at login" "dev.rs.dnsmasq.plist" "$(ls "$RSDEV_LAUNCHAGENTS")"
for f in "$RSDEV_VAR"/launchd/dev.rs.app.demo.*; do assert_ok "$(basename "$f") is valid" plutil -lint "$f"; done
assert_lacks "jobs don't restart themselves" KeepAlive "$(cat "$RSDEV_VAR"/launchd/dev.rs.app.demo.*)"
assert_eq "Vite's command" "run dev:vite -- --host demo.rs.test --port $p2 --strictPort" "$(cat "$demo/called.dev:vite")"
assert_contains "Vite's key" "VITE_DEV_SERVER_KEY=$RSDEV_CERTS/demo.key.pem" "$(cat "$demo/env.dev:vite")"
assert_contains "Vite's certificate" "VITE_DEV_SERVER_CERT=$RSDEV_CERTS/demo.pem" "$(cat "$demo/env.dev:vite")"
assert_eq "server's command" "run dev:server" "$(cat "$demo/called.dev:server")"
assert_ok "Postgres is up" test -e "$STUB_STATE/service.postgres"
assert_ok "app_running" app_running demo
rc=0; app_running two || rc=$?; assert_eq "app_running: stopped" 1 "$rc"
touch "$STUB_STATE/launchctl-broken"; rc=0; app_running demo || rc=$?; assert_eq "app_running: can't tell" 2 "$rc"; rm "$STUB_STATE/launchctl-broken"
assert_contains "already running" "already running" "$(rsdev up demo 2>&1)"
status="$(rsdev status 2>&1)"
assert_contains "status: URL" "https://demo.rs.test" "$status"
assert_contains "status: port" "$p1" "$status"
assert_contains "status: server runs" "running, port $p1" "$status"
assert_contains "status: memory" "MB" "$status"
assert_contains "status: stopped app" "stopped" "$(printf '%s' "$status" | grep -A1 two.rs.test)"
: > "$STUB_LOG"; rsdev status >/dev/null 2>&1; assert_lacks "status needs no sudo" sudo "$(calls)"

assert_ok "second app" rsdev up two
assert_ok "down demo" rsdev down demo
assert_ok "Postgres stays for the other app" test -e "$STUB_STATE/service.postgres"
assert_eq "demo's jobs are gone" "" "$(jobs_of demo)"
assert_fail "down removes public/hot" test -e "$demo/public/hot"
assert_ok "down again" rsdev down demo
rsdev down two >/dev/null 2>&1
assert_fail "Postgres stops with the last app" test -e "$STUB_STATE/service.postgres"

# A grandchild in its own process group that ignores SIGTERM
sleep 300 & bystander=$!
touch "$demo/stubborn"; rsdev up demo >/dev/null 2>&1; pid="$(cat "$demo/stubborn.pid")"
assert_ok "stubborn grandchild runs" kill -0 "$pid"
rsdev down demo >/dev/null 2>&1
assert_fail "down ends it" kill -0 "$pid"
assert_ok "an unrelated process survives" kill -0 "$bystander"
rm "$demo/stubborn"

# Failed build
touch "$demo/crash"; start=$SECONDS
out="$(rsdev up demo 2>&1)"; rc=$?
assert_eq "a failed build fails up" 1 "$rc"
assert_ok "quickly" test $((SECONDS - start)) -le 5
assert_contains "shows the compiler error" "error[E0425]" "$out"
assert_eq "jobs stay, so a fix recovers" "queue server vite" "$(jobs_of demo)"
assert_ok "the previous log is kept" test -f "$RSDEV_VAR/log/demo/server.log.1"
assert_contains "status: a broken build is not called running" "not answering" "$(rsdev status 2>&1 | grep "  server")"
rm "$demo/crash"; rsdev down demo >/dev/null 2>&1

# Port taken
echo caddy > "$STUB_STATE/port.$p1"
out="$(rsdev up demo 2>&1)"; rc=$?
assert_eq "busy port fails" 1 "$rc"
assert_contains "names the program" "caddy" "$out"
assert_eq "starts nothing" "" "$(jobs_of demo)"
rm "$STUB_STATE/port.$p1"

# A database address the owner changed by hand
other='postgres://me:s3cret@staging.internal/shop'; ours="$(dotenv_get "$demo/.env" DATABASE_URL)"
dotenv_set "$demo/.env" DATABASE_URL "$other"
out="$(rsdev up demo 2>&1)"
assert_eq "up keeps it" "$other" "$(dotenv_get "$demo/.env" DATABASE_URL)"
assert_contains "and says so" "staging.internal/shop" "$out"
assert_lacks "without the password" s3cret "$out"
assert_fail "and Postgres isn't needed" test -e "$STUB_STATE/service.postgres"
rsdev down demo >/dev/null 2>&1
dotenv_set "$demo/.env" DATABASE_URL "$ours?sslmode=disable"; rsdev init demo >/dev/null 2>&1
rsdev up demo >/dev/null 2>&1
assert_eq "options after our own address stay" "$ours?sslmode=disable" "$(dotenv_get "$demo/.env" DATABASE_URL)"
assert_ok "and it is still ours" test -e "$STUB_STATE/service.postgres"
rsdev down demo >/dev/null 2>&1; dotenv_set "$demo/.env" DATABASE_URL "$ours"

# Manifest switches
printf 'framework: laravel-rust\nqueue: false\nvite: false\n' > "$demo/.rsdev/rsdev.yml"
rsdev up demo >/dev/null 2>&1
assert_eq "queue and Vite off" "server" "$(jobs_of demo)"
printf 'framework: laravel-rust\nqueue: false\n' > "$demo/.rsdev/rsdev.yml"
rsdev up demo >/dev/null 2>&1
assert_eq "up starts what is missing" "server vite" "$(jobs_of demo)"

# shellcheck disable=SC2329  # called by cmd_logs
tail() { printf '%s\n' "$*"; }
assert_contains "logs of one process" "$RSDEV_VAR/log/demo/server.log" "$(cmd_logs demo server)"
assert_contains "logs of all" "$RSDEV_VAR/log/demo/vite.log" "$(cmd_logs demo)"
assert_fail "unknown process" cmd_logs demo web
unset -f tail

assert_ok "teardown with an app running" rsdev teardown
assert_eq "stops it first" "" "$(jobs_of demo)"
report
