#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest dotenv laravel services db app
running=''
app_running() { case " $running " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
up() { [ -e "$STUB_STATE/service.$1" ] && echo up || echo down; }
keys() { grep -E '^REDIS_(URL|DB|CACHE_DB)=' "$RSDEV_PROJECTS/$1/.env" | tr '\n' ' '; }
use_redis() { sed -i '' 's/redis: false/redis: true/' "$RSDEV_PROJECTS/$1/.rsdev/rsdev.yml"; }
rsdev setup >/dev/null 2>&1
for a in one two off; do fixture_app "$a"; rsdev init "$a" >/dev/null 2>&1; done

assert_eq "off: no key is touched" "REDIS_URL=redis://127.0.0.1:6379 REDIS_DB=0 REDIS_CACHE_DB=1 " "$(keys off)"
assert_eq "off: not a service it needs" "postgres" "$(app_services off)"
assert_lacks "off: never started" "--wait-timeout 60 redis" "$(calls)"

mkdir "$RSDEV_PROJECTS/stranger"
assert_eq "an app rs.dev doesn't know runs commands without complaint" "laravel args: list" "$(rsdev laravel stranger list 2>&1)"
cp "$RSDEV_PROJECTS/off/.rsdev/rsdev.yml" "$SANDBOX/yml"; echo nonsense >> "$RSDEV_PROJECTS/off/.rsdev/rsdev.yml"
assert_fail "a broken manifest stops a command" rsdev laravel off list
cp "$SANDBOX/yml" "$RSDEV_PROJECTS/off/.rsdev/rsdev.yml"

use_redis one; use_redis two
laravel_configure_env one; laravel_configure_env two
assert_eq "first app" "REDIS_URL=redis://127.0.0.1:30001 REDIS_DB=0 REDIS_CACHE_DB=1 " "$(keys one)"
assert_eq "second app gets its own" "REDIS_URL=redis://127.0.0.1:30001 REDIS_DB=2 REDIS_CACHE_DB=3 " "$(keys two)"
assert_eq "both services" "postgres redis" "$(app_services one | tr '\n' ' ' | sed 's/ $//')"

app_services_up one
compose="$(cat "$RSDEV_ETC/docker/compose.yml")"
assert_eq "Redis starts" up "$(up redis)"
assert_contains "loopback only" '- "127.0.0.1:30001:6379"' "$compose"
assert_contains "image" "image: redis:7-alpine" "$compose"
assert_contains "room for 128 apps" '"--databases", "256"' "$compose"
assert_contains "volume" "name: rsdev_redis" "$compose"

running='one two off'; services_stop_unused; assert_eq "two users" up "$(up redis)"
running='two off';     services_stop_unused; assert_eq "one user" up "$(up redis)"
running='off';         services_stop_unused; assert_eq "no user left" down "$(up redis)"
assert_eq "Postgres stays for the other app" up "$(up postgres)"
running=''; services_stop_unused

# A compose file from before Redis was added
printf 'services:\n  postgres:\n' > "$RSDEV_ETC/docker/compose.yml"
services_stop_unused; assert_contains "stopping brings an old compose file up to date" "redis:7-alpine" "$(cat "$RSDEV_ETC/docker/compose.yml")"

state_set two INDEX 127; assert_ok "the last pair fits" laravel_configure_env two
assert_contains "254 and 255" "REDIS_DB=254 REDIS_CACHE_DB=255" "$(keys two)"
state_set two INDEX 128; before="$(cat "$RSDEV_PROJECTS/two/.env")"
out="$( (laravel_configure_env two) 2>&1)"; rc=$?
assert_eq "one more fails" 1 "$rc"
assert_contains "and says why" "128 apps" "$out"
assert_eq "changing nothing" "$before" "$(cat "$RSDEV_PROJECTS/two/.env")"
state_set two INDEX 1

# Purging clears the numbers, because the next app may get them.
: > "$STUB_LOG"
rsdev remove off --purge --yes >/dev/null 2>&1
assert_lacks "Redis was never used: not started" "FLUSHDB" "$(calls)"
touch "$STUB_STATE/volume.rsdev_redis"; : > "$STUB_LOG"
rsdev remove two --purge --yes >/dev/null 2>&1
assert_eq "purge clears only that app's databases" "2 3" "$(calls | sed -n 's/.*redis-cli -n \([0-9]*\) FLUSHDB.*/\1/p' | tr '\n' ' ' | sed 's/ $//')"
assert_eq "and stops Redis" down "$(up redis)"
assert_contains "status shows Redis" "redis      stopped" "$(rsdev status 2>&1)"
report
