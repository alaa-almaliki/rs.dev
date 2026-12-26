#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common manifest

put() { mkdir -p "$RSDEV_PROJECTS/$1/.rsdev"; cat > "$RSDEV_PROJECTS/$1/.rsdev/rsdev.yml"; }
put demo <<'Y'
# demo
framework: laravel-rust
queue: true
vite: true   # hot reload
services: { postgres: true, redis: false }
Y
echo 'framework: laravel-rust' | put bare
printf 'framework: laravel-rust\nqueue: maybe\n' | put bad
echo 'framework: laravel' | put php
printf 'framework: laravel-rust\nservices:\n  redis: true\n' | put block
printf 'framework: laravel-rust\nservices: { mysql: true }\n' | put mysql
printf 'framework: laravel-rust\nqeue: false\n' | put typo
printf 'framework: laravel-rust\nqueue: false\nservices: {redis: true}' | put tight

assert_eq "framework"        "laravel-rust" "$(manifest_get demo framework)"
assert_eq "queue"            "true"  "$(manifest_get demo queue)"
assert_eq "comment"          "true"  "$(manifest_get demo vite)"
assert_eq "redis"            "false" "$(manifest_get demo redis)"
assert_eq "postgres default" "true"  "$(manifest_get bare postgres)"
assert_eq "redis default"    "false" "$(manifest_get bare redis)"
assert_eq "queue default"    "true"  "$(manifest_get bare queue)"
assert_eq "queue off"        "false" "$(manifest_get tight queue)"
assert_eq "no spaces in braces, no final newline" "true" "$(manifest_get tight redis)"
assert_eq "postgres default beside redis" "true" "$(manifest_get tight postgres)"
assert_fail "bad boolean"    manifest_get bad queue
assert_fail "bad framework"  manifest_get php framework
assert_fail "block-style services" manifest_get block redis
assert_fail "unknown service" manifest_get mysql postgres
assert_fail "misspelt key"   manifest_get typo queue
assert_contains "error names the line" "qeue: false" "$(manifest_get typo queue 2>&1)"
assert_fail "missing manifest" manifest_get none queue

mkdir -p "$RSDEV_PROJECTS/new"
manifest_write_default new
assert_eq "default manifest" "laravel-rust true true true false" \
  "$(for k in framework queue vite postgres redis; do manifest_get new $k; done | tr '\n' ' ' | sed 's/ $//')"
echo '# mine' >> "$RSDEV_PROJECTS/new/.rsdev/rsdev.yml"
manifest_write_default new
assert_contains "an existing manifest is kept" "# mine" "$(cat "$RSDEV_PROJECTS/new/.rsdev/rsdev.yml")"
report
