#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest dotenv services
rsdev setup >/dev/null 2>&1
fixture_app demo; rsdev init demo >/dev/null 2>&1
fixture_app own; dotenv_set "$RSDEV_PROJECTS/own/.env" DATABASE_URL postgres://me@db.internal/shop; rsdev init own >/dev/null 2>&1
printf '#!/bin/sh\n[ "$1" = --version ] && echo "Laravel CLI 0.5.5" || echo "laravel $*" >> "$STUB_LOG"\n[ "$1" != migrate ] || [ ! -e "$STUB_STATE/migrate-bad" ]\n' > "$RSDEV_TOOLCHAIN/bin/laravel"
sql() { cat "$STUB_STATE/sql" 2>/dev/null; }
clear_calls() { : > "$STUB_LOG"; : > "$STUB_STATE/sql"; : > "$STUB_STATE/restored"; }
run_as_running() { echo 4242 > "$STUB_STATE/job.dev.rs.app.demo.server"; rc=0; out="$("$@" 2>&1)" || rc=$?; rm "$STUB_STATE/job.dev.rs.app.demo.server"; }
cd "$SANDBOX" || exit 1
clear_calls

for c in shell dump "restore x.sql" reset; do
  # shellcheck disable=SC2086
  out="$(rsdev db own $c --yes 2>&1)"; rc=$?
  assert_eq "own database: $c refuses" 1 "$rc"
  assert_contains "own database: $c says why" "its own database" "$out"
done
assert_eq "and touches nothing" "" "$(sql)$(calls | grep ' exec ')"
assert_fail "unknown app" rsdev db nope
assert_fail "unknown action" rsdev db demo drop

echo 'select 1;' | rsdev db demo >/dev/null 2>&1
assert_contains "shell is the default, as the app's own role" "psql -U app_demo -d app_demo" "$(calls)"
assert_fail "Postgres is stopped again" test -e "$STUB_STATE/service.postgres"

# A command keeps the services it needs, whatever else stops meanwhile
fixture_app two; rsdev init two >/dev/null 2>&1
peek='rsdev() { "$RSDEV_ROOT/bin/rsdev" "$@"; }; rsdev down two >/dev/null 2>&1; [ -e "$STUB_STATE/service.postgres" ] && echo up > "$STUB_STATE/seen" || echo down > "$STUB_STATE/seen"'
{ sleep 1; bash -c "$peek"; } | rsdev db demo >/dev/null 2>&1
assert_eq "Postgres stays under an open shell" up "$(cat "$STUB_STATE/seen")"
assert_fail "and stops after it" test -e "$STUB_STATE/service.postgres"
cp "$RSDEV_TOOLCHAIN/bin/laravel" "$SANDBOX/laravel"; printf '#!/bin/bash\n%s\n' "$peek" > "$RSDEV_TOOLCHAIN/bin/laravel"
rm "$STUB_STATE/seen"; rsdev laravel demo migrate >/dev/null 2>&1
assert_eq "and under a migration" up "$(cat "$STUB_STATE/seen")"
mkdir -p "$RSDEV_TOOLCHAIN/cargo/bin"; cp "$RSDEV_TOOLCHAIN/bin/laravel" "$RSDEV_TOOLCHAIN/cargo/bin/cargo"
rm "$STUB_STATE/seen"; rsdev cargo demo test posts >/dev/null 2>&1
assert_eq "and under the app's tests" up "$(cat "$STUB_STATE/seen")"
assert_fail "and stops after them" test -e "$STUB_STATE/service.postgres"
rsdev cargo demo fmt >/dev/null 2>&1
assert_eq "but formatting doesn't start it" down "$(cat "$STUB_STATE/seen")"
cp "$SANDBOX/laravel" "$RSDEV_TOOLCHAIN/bin/laravel"
assert_fail "and stops after that" test -e "$STUB_STATE/service.postgres"
mkdir -p "$RSDEV_VAR/service-users"; printf 'Mon Jan 1 00:00:00 2001\npostgres\n' > "$RSDEV_VAR/service-users/$$"
rsdev laravel demo list >/dev/null 2>&1
assert_fail "a dead command's leftover note doesn't hold it" test -e "$STUB_STATE/service.postgres"

# dump
out="$(rsdev db demo dump 2>&1)"; file="$(ls "$RSDEV_VAR"/backups/demo-*.sql.gz 2>/dev/null)"
assert_contains "dump says where" "$file" "$out"
assert_contains "dump holds the data" "CREATE TABLE users" "$(gunzip -c "$file")"
assert_contains "dump is portable" "--no-owner --no-acl" "$(calls)"
assert_eq "only the owner can read it" 600 "$(stat -f %Lp "$file")"
assert_ok "dump to a named file" rsdev db demo dump mine.sql.gz
assert_ok "it is there" gzip -t "$SANDBOX/mine.sql.gz"
before="$(shasum mine.sql.gz)"
assert_fail "never overwrites a file" rsdev db demo dump mine.sql.gz
assert_eq "so it is unchanged" "$before" "$(shasum mine.sql.gz)"
assert_ok "a name with an apostrophe" rsdev db demo dump "it's.sql.gz"
touch "$STUB_STATE/dump-bad"
assert_fail "and a failed one" rsdev db demo dump "it's bad.sql.gz"
assert_eq "leave nothing else behind" "$SANDBOX/it's.sql.gz" "$(find "$SANDBOX" -maxdepth 1 -name "it's*")"
assert_fail "a failed dump fails" rsdev db demo dump bad.sql.gz
assert_eq "and leaves no file" "" "$(find "$SANDBOX" -maxdepth 1 -name 'bad.sql*')"
rm "$STUB_STATE/dump-bad"

# restore
clear_calls
assert_fail "restore needs confirmation" rsdev db demo restore mine.sql.gz
assert_fail "reset needs confirmation" rsdev db demo reset
assert_fail "a missing file" rsdev db demo restore nope.sql --yes
run_as_running rsdev db demo restore mine.sql.gz --yes
assert_eq "restore refuses while the app runs" 1 "$rc"; assert_contains "and says what to do" "rsdev down demo" "$out"
run_as_running rsdev db demo reset --yes; assert_eq "reset too" 1 "$rc"
assert_eq "none of these touch the database" "" "$(sql)$(cat "$STUB_STATE/restored")"

touch "$STUB_STATE/restore-bad"
assert_fail "a failed restore fails" rsdev db demo restore mine.sql.gz --yes
assert_lacks "and never renames the current database" "RENAME" "$(sql)"
assert_lacks "or drops it" "DROP DATABASE IF EXISTS app_demo" "$(sql)"
rm "$STUB_STATE/restore-bad"; clear_calls
head -c 30 mine.sql.gz > cut.sql.gz
assert_fail "a damaged file fails" rsdev db demo restore cut.sql.gz --yes
assert_lacks "and changes nothing" "RENAME" "$(sql)"
clear_calls
assert_ok "restore" rsdev db demo restore mine.sql.gz --yes
assert_contains "loads the file" "CREATE TABLE users" "$(cat "$STUB_STATE/restored")"
assert_contains "stops at the first error" "ON_ERROR_STOP=1 -U app_demo -d restore_app_demo" "$(calls)"
assert_contains "then swaps" "ALTER DATABASE restore_app_demo RENAME TO app_demo" "$(sql)"
assert_contains "and keeps other apps out" "REVOKE CONNECT ON DATABASE restore_app_demo FROM PUBLIC" "$(sql)"
gunzip -c mine.sql.gz > plain.sql; : > "$STUB_STATE/restored"
assert_ok "restore plain SQL" rsdev db demo restore plain.sql --yes
assert_contains "loads it" "CREATE TABLE users" "$(cat "$STUB_STATE/restored")"

# The owner points .env at another database
other='postgres://me:s3cret@staging.internal/shop'
dotenv_set "$RSDEV_PROJECTS/two/.env" DATABASE_URL "$other"; clear_calls
out="$(rsdev db two reset --yes 2>&1)"; rc=$?
assert_eq "db refuses" 1 "$rc"; assert_lacks "and never migrates the other one" "laravel migrate" "$(calls)"
assert_contains "names the way back" "rsdev init two --use-postgres" "$out"
assert_lacks "without showing the password" s3cret "$out"

# reset
clear_calls
assert_ok "reset" rsdev db demo reset --yes
assert_contains "drops" "DROP DATABASE IF EXISTS app_demo WITH (FORCE)" "$(sql)"
assert_contains "creates" "CREATE DATABASE app_demo" "$(sql)"
assert_contains "migrates" "laravel migrate" "$(calls)"
touch "$STUB_STATE/migrate-bad"
out="$(rsdev db demo reset --yes 2>&1)"; rc=$?
assert_eq "a failed migration fails reset" 1 "$rc"
assert_contains "and gives the command to retry" "rsdev laravel demo migrate" "$out"
assert_fail "Postgres is stopped at the end" test -e "$STUB_STATE/service.postgres"
report
