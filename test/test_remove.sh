#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest dotenv
rsdev setup >/dev/null 2>&1
fixture_app demo; rsdev init demo >/dev/null 2>&1
dir="$RSDEV_PROJECTS/demo"
printf '#!/bin/sh\necho "cargo $* in $PWD" >> "$STUB_LOG"\n' > "$RSDEV_TOOLCHAIN/cargo/bin/cargo"; chmod +x "$RSDEV_TOOLCHAIN/cargo/bin/cargo"
running() { echo 4242 > "$STUB_STATE/job.dev.rs.app.demo.server"; }
code() { (cd "$RSDEV_PROJECTS" && find . -type f -exec shasum {} + | sort); }

: > "$STUB_LOG"; running
assert_fail "clean refuses while the app runs" rsdev clean demo
touch "$STUB_STATE/launchctl-broken"; assert_fail "or may be running" rsdev clean demo; rm "$STUB_STATE/launchctl-broken"
assert_lacks "and runs nothing" "cargo clean" "$(calls)"
rm "$STUB_STATE/job.dev.rs.app.demo.server"
assert_ok "clean" rsdev clean demo
assert_contains "runs cargo clean in the app" "cargo clean in $dir" "$(calls)"
assert_fail "clean: unknown app" rsdev clean nope

before="$(code)"; state="$(grep -v REGISTERED "$RSDEV_VAR/apps/demo")"
assert_fail "remove: unknown app" rsdev remove nope
assert_fail "remove: unknown option" rsdev remove demo --all
assert_fail "purge needs confirmation" rsdev remove demo --purge
assert_eq "and changes nothing" "1 yes" "$(state_get demo REGISTERED) $([ -f "$RSDEV_ETC/nginx/sites/demo.conf" ] && echo yes)"

running; : > "$STUB_LOG"; : > "$STUB_STATE/sql"
assert_ok "remove" rsdev remove demo
assert_fail "stops the app" test -e "$STUB_STATE/job.dev.rs.app.demo.server"
assert_fail "removes its web address" test -e "$RSDEV_ETC/nginx/sites/demo.conf"
assert_eq "removes its certificate" "" "$(find "$RSDEV_CERTS" -name 'demo*')"
assert_contains "reloads nginx" "-s reload" "$(calls)"
assert_eq "not registered" 0 "$(state_get demo REGISTERED)"
assert_eq "ports and password stay" "$state" "$(grep -v REGISTERED "$RSDEV_VAR/apps/demo")"
assert_eq "database stays" "" "$(cat "$STUB_STATE/sql")"
assert_eq "code stays" "$before" "$(code)"
assert_ok "remove again" rsdev remove demo
assert_ok "init brings it back" rsdev init demo
assert_eq "with the same database and ports" "$state" "$(grep -v REGISTERED "$RSDEV_VAR/apps/demo")"
assert_eq "and .env" "$before" "$(code)"

fixture_app demo-key; key="$(shasum "$RSDEV_CERTS/demo.key.pem")"
assert_ok "demo has a key" test -s "$RSDEV_CERTS/demo.key.pem"
rsdev init demo-key >/dev/null 2>&1; rsdev remove demo-key >/dev/null 2>&1
assert_eq "an app called demo-key doesn't touch demo's key" "$key" "$(shasum "$RSDEV_CERTS/demo.key.pem")"
rm -r "$RSDEV_PROJECTS/demo-key"

rsdev remove demo >/dev/null 2>&1
touch "$STUB_STATE/docker-down"
assert_fail "purge needs Docker" rsdev remove demo --purge --yes
assert_ok "and forgets nothing without it" test -f "$RSDEV_VAR/apps/demo"
rm "$STUB_STATE/docker-down"
mkdir -p "$RSDEV_VAR/backups" "$RSDEV_VAR/log/demo"; touch "$RSDEV_VAR/backups/demo-1.sql.gz"
assert_ok "purge works after remove" rsdev remove demo --purge --yes
assert_contains "drops the database" "DROP DATABASE IF EXISTS app_demo WITH (FORCE)" "$(cat "$STUB_STATE/sql")"
assert_contains "and the copies its tests made" "WHERE datdba = (SELECT oid FROM pg_roles WHERE rolname = 'app_demo')" "$(cat "$STUB_STATE/sql")"
assert_contains "and the role" "DROP ROLE IF EXISTS app_demo" "$(cat "$STUB_STATE/sql")"
assert_fail "forgets ports and password" test -e "$RSDEV_VAR/apps/demo"
assert_fail "deletes logs" test -e "$RSDEV_VAR/log/demo"
assert_ok "keeps backups" test -e "$RSDEV_VAR/backups/demo-1.sql.gz"
assert_eq "keeps the code" "$before" "$(code)"
assert_fail "Postgres is stopped at the end" test -e "$STUB_STATE/service.postgres"

fixture_app own; dotenv_set "$RSDEV_PROJECTS/own/.env" DATABASE_URL postgres://me@db.internal/shop; rsdev init own >/dev/null 2>&1
assert_ok "purge an app with its own database" rsdev remove own --purge --yes
assert_fail "forgets it" test -e "$RSDEV_VAR/apps/own"
report
