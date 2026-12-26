#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state

state_allocate one; state_allocate two
password="$(state_get one DB_PASSWORD)"
state_allocate one
assert_eq "first app"        "30100 30101" "$(state_get one SERVER_PORT) $(state_get one VITE_PORT)"
assert_eq "second app"       "30110"       "$(state_get two SERVER_PORT)"
assert_eq "indexes"          "0 1"         "$(state_get one INDEX) $(state_get two INDEX)"
assert_eq "mode 600"         "600"         "$(stat -f %Lp "$RSDEV_VAR/apps/one")"
assert_ok "password is 32 hex characters" grep -Eqx 'DB_PASSWORD=[0-9a-f]{32}' "$RSDEV_VAR/apps/one"
assert_eq "allocating again keeps the password" "$password" "$(state_get one DB_PASSWORD)"
assert_eq "passwords differ" yes "$([ "$password" != "$(state_get two DB_PASSWORD)" ] && echo yes)"

echo caddy > "$STUB_STATE/port.30120"
state_allocate three
assert_eq "skips busy block" "30130"       "$(state_get three SERVER_PORT)"
echo caddy > "$STUB_STATE/port.30141"
state_allocate four
assert_eq "skips a block with a busy Vite port" "30150" "$(state_get four SERVER_PORT)"
assert_eq "port_owner names it" caddy "$(port_owner 30120)"
assert_eq "port_owner is empty for a free port" "" "$(port_owner 30199)"

assert_eq "nothing registered yet" "" "$(state_apps)"
state_set two REGISTERED 1; state_set one REGISTERED 1
assert_eq "registered apps" $'one\ntwo' "$(state_apps)"
state_set two REGISTERED 0
assert_eq "unregistered" one "$(state_apps)"
state_set one NEW_KEY 'a=b/c&d\e'
assert_eq "values are literal" 'a=b/c&d\e' "$(state_get one NEW_KEY)"
assert_eq "still mode 600" 600 "$(stat -f %Lp "$RSDEV_VAR/apps/one")"
assert_eq "unknown app reads as empty" "" "$(state_get nope INDEX)"

for a in p1 p2 p3 p4 p5; do state_allocate "$a" & done; wait
assert_eq "parallel allocations don't collide" "" "$(cat "$RSDEV_VAR"/apps/* | grep '^INDEX=' | sort | uniq -d)"
report
