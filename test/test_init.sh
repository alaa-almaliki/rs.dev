#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest dotenv
fixture_app demo
dir="$RSDEV_PROJECTS/demo"; fixtures="$RSDEV_ROOT/test/fixtures"

assert_fail "needs setup first" rsdev init demo
assert_eq "and creates nothing" "" "$(ls "$RSDEV_VAR/apps" 2>/dev/null)"
rsdev setup >/dev/null 2>&1

assert_fail "missing folder" rsdev init nope
mkdir -p "$RSDEV_PROJECTS/other"; printf '[package]\nname = "other"\n[dependencies]\n# laravel-rust\nserde = "1"\n' > "$RSDEV_PROJECTS/other/Cargo.toml"
assert_fail "not a Laravel Rust app" rsdev init other
assert_eq "creates nothing for them" "Cargo.toml" "$(ls -A "$RSDEV_PROJECTS/other"; ls "$RSDEV_VAR/apps")"
assert_fail "unknown option" rsdev init demo --postgres

: > "$STUB_LOG"
out="$(rsdev init demo 2>&1)"; rc=$?
assert_eq "init succeeds" 0 "$rc"
url="postgres://app_demo:$(state_get demo DB_PASSWORD)@127.0.0.1:30000/app_demo"
assert_eq "only these .env lines change" "< APP_URL=http://localhost:8000
< DATABASE_URL=postgres://postgres@127.0.0.1/laravel
> APP_URL=https://demo.rs.test
> DATABASE_URL=$url
> REVERB_SERVER_HOST=127.0.0.1
> SERVER_HOST=127.0.0.1
> SERVER_PORT=30100" "$(diff "$fixtures/env.example" "$dir/.env" | grep '^[<>]' | LC_ALL=C sort)"
assert_ok "src/app.rs is untouched" cmp "$fixtures/app.rs" "$dir/src/app.rs"
assert_contains "prints the line to add" 'middleware.trust_proxies(["127.0.0.1"]);' "$out"
assert_contains "prints the migrate command" "rsdev laravel demo migrate" "$out"
assert_eq "toolchain file" $'[toolchain]\nchannel = "1.100.1"\ncomponents = ["rustfmt", "clippy", "rust-src"]' "$(cat "$dir/rust-toolchain.toml")"
assert_ok "manifest" test -f "$dir/.rsdev/rsdev.yml"
assert_contains "whose advice works on a running app" "rsdev down demo && rsdev up demo" "$(head -1 "$dir/.rsdev/rsdev.yml")"
assert_ok "certificate" test -f "$RSDEV_CERTS/demo.pem"
assert_ok "vhost" test -f "$RSDEV_ETC/nginx/sites/demo.conf"
assert_eq "registered, managed" "1 1" "$(state_get demo REGISTERED) $(state_get demo DB_MANAGED)"
assert_contains "database created" "CREATE DATABASE app_demo" "$(cat "$STUB_STATE/sql")"
assert_fail "Postgres is stopped again, as nothing runs" test -e "$STUB_STATE/service.postgres"
assert_lacks "password never on a command line" "$(state_get demo DB_PASSWORD)" "$(calls)$out"

snap() { find "$dir" "$RSDEV_VAR/apps" "$RSDEV_ETC" "$RSDEV_CERTS" -type f -exec stat -f '%N %m %i' {} + | sort; }
first="$(snap)"; : > "$STUB_LOG"
assert_ok "second init" rsdev init demo
assert_eq "changes no file" "$first" "$(snap)"
assert_lacks "and needs no sudo" "sudo" "$(calls)"

# An app with its own database, toolchain, manifest and proxy setting
fixture_app own; own="$RSDEV_PROJECTS/own"
dotenv_set "$own/.env" DATABASE_URL postgres://me@db.internal/shop
echo '[toolchain]' > "$own/rust-toolchain.toml"
mkdir "$own/.rsdev"; printf 'framework: laravel-rust\nqueue: false\n' > "$own/.rsdev/rsdev.yml"
sed -i '' 's/^\( *\)middleware.web(|web| {/\1middleware.trust_proxies(["127.0.0.1"]);\n&/' "$own/src/app.rs"
: > "$STUB_STATE/sql"
out="$(rsdev init own 2>&1)"
assert_eq "own database stays" postgres://me@db.internal/shop "$(dotenv_get "$own/.env" DATABASE_URL)"
assert_contains "and it says so" "--use-postgres" "$out"
assert_eq "not managed" 0 "$(state_get own DB_MANAGED)"
assert_eq "no database is created" "" "$(cat "$STUB_STATE/sql")"
assert_eq "toolchain file kept" '[toolchain]' "$(cat "$own/rust-toolchain.toml")"
assert_eq "manifest kept" false "$(manifest_get own queue)"
assert_lacks "already trusts the proxy" "trust_proxies" "$out"
assert_eq "second app's port" 30110 "$(dotenv_get "$own/.env" SERVER_PORT)"
out="$(rsdev init own --use-postgres 2>&1)"
assert_contains "switches database" "@127.0.0.1:30000/app_own" "$(dotenv_get "$own/.env" DATABASE_URL)"
assert_contains "says no data was copied" "no data was copied" "$out"
assert_contains "and names the old one, without its password" "db.internal/shop" "$out"
assert_eq "managed now" 1 "$(state_get own DB_MANAGED)"

fixture_app shop-2
out="$(rsdev init shop-2 2>&1)"; rc=$?
assert_eq "a name that clashes with shop's test databases is refused" 1 "$rc"
assert_contains "and says why" "test databases" "$out"
assert_fail "nothing is allocated" test -e "$RSDEV_VAR/apps/shop-2"
assert_contains "new refuses it too" "test databases" "$(rsdev new shop-3 2>&1)"
assert_fail "before creating anything" test -e "$RSDEV_PROJECTS/shop-3"
mv "$RSDEV_PROJECTS/shop-2" "$RSDEV_PROJECTS/shop2"; assert_ok "without the hyphen it's fine" rsdev init shop2

fixture_app sqlite; dotenv_set "$RSDEV_PROJECTS/sqlite/.env" DB_CONNECTION sqlite
assert_ok "init an SQLite app" rsdev init sqlite
assert_eq "its database is left alone" "0 postgres://postgres@127.0.0.1/laravel" "$(state_get sqlite DB_MANAGED) $(dotenv_get "$RSDEV_PROJECTS/sqlite/.env" DATABASE_URL)"

fixture_app cloned; rm "$RSDEV_PROJECTS/cloned/.env"
out="$(rsdev init cloned 2>&1)"
assert_contains ".env is made from .env.example" "https://cloned.rs.test" "$(cat "$RSDEV_PROJECTS/cloned/.env")"
assert_contains "and says a key is needed" "key:generate" "$out"
fixture_app noenv; rm "$RSDEV_PROJECTS/noenv/.env" "$RSDEV_PROJECTS/noenv/.env.example"
assert_fail "no .env at all" rsdev init noenv
assert_fail "allocates nothing for it" test -e "$RSDEV_VAR/apps/noenv"

fixture_app stale; dotenv_set "$RSDEV_PROJECTS/stale/.env" DATABASE_URL postgres://app_stale:oldpassword@127.0.0.1:30000/app_stale
rsdev init stale >/dev/null 2>&1
assert_eq "an old rs.dev password is replaced" "postgres://app_stale:$(state_get stale DB_PASSWORD)@127.0.0.1:30000/app_stale" "$(dotenv_get "$RSDEV_PROJECTS/stale/.env" DATABASE_URL)"
report
