#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest services db app
running=''
app_running() { [ "$running" != unknown ] || return 2; case " $running " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
up() { [ -e "$STUB_STATE/service.$1" ] && echo up || echo down; }

service_up postgres
compose="$RSDEV_ETC/docker/compose.yml"
assert_eq "published on loopback only" '- "127.0.0.1:30000:5432"' "$(grep -E '^ *- "?[0-9.]*:?[0-9]+:[0-9]+' "$compose" | sed 's/^ *//' | grep 5432)"
assert_lacks "never on every address" "0.0.0.0" "$(cat "$compose")"
assert_eq "the only Postgres mount" "- postgres:/var/lib/postgresql/data" "$(grep '/var/lib/postgresql' "$compose" | sed 's/^ *//')"
assert_contains "named volume" "name: rsdev_postgres" "$(cat "$compose")"
assert_contains "image" "image: postgres:17-bookworm" "$(cat "$compose")"
assert_eq "admin password mode" 600 "$(stat -f %Lp "$RSDEV_VAR/postgres-password")"
admin="$(cat "$RSDEV_VAR/postgres-password")"
service_up postgres
assert_eq "admin password is generated once" "$admin" "$(cat "$RSDEV_VAR/postgres-password")"
assert_lacks "admin password is not in the compose file" "$admin" "$(cat "$compose")"

for a in one two; do
  mkdir -p "$RSDEV_PROJECTS/$a/.rsdev"
  printf 'framework: laravel-rust\nservices: { postgres: true, redis: false }\n' > "$RSDEV_PROJECTS/$a/.rsdev/rsdev.yml"
  state_allocate "$a"; state_set "$a" REGISTERED 1; state_set "$a" DB_MANAGED 1
done
running='one two'; services_stop_unused; assert_eq "two apps running" up "$(up postgres)"
running='two';     services_stop_unused; assert_eq "one app left" up "$(up postgres)"
running=unknown;   services_stop_unused; assert_eq "can't tell what runs" up "$(up postgres)"
running='two'; echo 'broken' > "$RSDEV_PROJECTS/two/.rsdev/rsdev.yml"
services_stop_unused 2>/dev/null; assert_eq "running app with a broken manifest" up "$(up postgres)"
running='';        services_stop_unused; assert_eq "last app stopped" down "$(up postgres)"

password="$(state_get one DB_PASSWORD)"
assert_eq "db_url" "postgres://app_one:$password@127.0.0.1:30000/app_one" "$(db_url one)"
db_ensure one
sql="$(cat "$STUB_STATE/sql")"
assert_contains "creates the database" "CREATE DATABASE app_one OWNER app_one" "$sql"
assert_contains "keeps other apps out" "REVOKE CONNECT ON DATABASE app_one FROM PUBLIC" "$sql"
assert_contains "tests may make their own copies of it" "ALTER ROLE app_one LOGIN CREATEDB PASSWORD" "$sql"
assert_contains "which starts from the postgres database" "GRANT CONNECT ON DATABASE postgres TO app_one" "$sql"
assert_lacks "no password in any command line" "$password" "$(cat "$STUB_LOG")"
assert_lacks "nor the admin password" "$admin" "$(cat "$STUB_LOG")"
touch "$STUB_STATE/service-bad"
assert_fail "a service that never gets healthy fails" service_up postgres
rm "$STUB_STATE/service-bad"

touch "$STUB_STATE/volume.rsdev_postgres"; : > "$STUB_LOG"
assert_ok "teardown" rsdev teardown
assert_contains "removes containers" "compose -p rsdev down" "$(cat "$STUB_LOG")"
assert_eq "keeps the volume" "" "$(grep -E ' -v( |$)|--volumes|volume rm' "$STUB_LOG")"
assert_ok "keeps the admin password" test -f "$RSDEV_VAR/postgres-password"
touch "$STUB_STATE/docker-down"
assert_ok "teardown works without Docker" rsdev teardown
assert_fail "purge needs Docker, to delete the data" rsdev teardown --purge --yes
assert_ok "and changes nothing without it" test -f "$RSDEV_VAR/apps/one"
rm "$STUB_STATE/docker-down"
assert_ok "purge" rsdev teardown --purge --yes
assert_fail "purge removes the volume" test -e "$STUB_STATE/volume.rsdev_postgres"
assert_fail "and the admin password" test -e "$RSDEV_VAR/postgres-password"
report
