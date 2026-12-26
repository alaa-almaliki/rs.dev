#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common

assert_ok   "plain name"        require_app_name demo
assert_ok   "digits, hyphens"   require_app_name my-app2
assert_fail "empty"             require_app_name ""
assert_fail "uppercase"         require_app_name Demo
assert_fail "underscore"        require_app_name my_app
assert_fail "leading hyphen"    require_app_name -demo
assert_fail "trailing hyphen"   require_app_name demo-
assert_fail "path"              require_app_name ../demo
assert_fail "second line"       require_app_name $'demo\nx'
assert_ok   "40 characters"     require_app_name "$(printf 'a%.0s' $(seq 40))"
assert_fail "41 characters"     require_app_name "$(printf 'a%.0s' $(seq 41))"
assert_eq   "ident"             "app_my_app" "$(app_ident my-app)"
assert_eq   "app_dir"           "$RSDEV_PROJECTS/demo" "$(app_dir demo)"

tpl="$SANDBOX/t"; out="$SANDBOX/o"
printf 'x={{VALUE}}\n' > "$tpl"
VALUE='a&b/c\d' render "$tpl" "$out"
assert_eq   "render is literal" 'x=a&b/c\d' "$(cat "$out")"
VALUE='{{VALUE}}' render "$tpl" "$out"
assert_eq   "values are not rendered again" 'x={{VALUE}}' "$(cat "$out")"
printf '{{A_KEY}}-{{A_KEY}} {{B}}' > "$tpl"
A_KEY=1 B='' render "$tpl" "$out"
assert_eq   "repeated and empty keys" '1-1 ' "$(cat "$out")"
printf '{{NOT_SET_ANYWHERE}}\n' > "$tpl"
echo before > "$out"
assert_fail "missing key fails" render "$tpl" "$out"
assert_eq   "missing key leaves the file" before "$(cat "$out")"
assert_eq   "no temp files left" "" "$(find "$SANDBOX" -name 'o.*')"

confirm_no_tty() { confirm "Delete?" </dev/null; }
assert_fail "no tty, no --yes"  confirm_no_tty
RSDEV_YES=1 assert_ok "--yes confirms" confirm_no_tty

slow_append() { local n; n="$(cat "$SANDBOX/n")"; sleep 0.1; echo $((n + 1)) > "$SANDBOX/n"; }
echo 0 > "$SANDBOX/n"
for i in 1 2 3 4; do /bin/bash -c '. "$RSDEV_ROOT/lib/common.sh"; eval "$1"; with_lock n slow_append' _ "$(declare -f slow_append)" & done; wait
assert_eq   "lock serialises"   4 "$(cat "$SANDBOX/n")"
assert_fail "lock passes failure on" with_lock n false
assert_ok   "lock is released after failure" with_lock n true
echo 99999999 > "$RSDEV_VAR/lock/n"
assert_ok   "a dead owner's lock is taken over" with_lock n true

ln -s "$RSDEV_ROOT/bin/rsdev" "$SANDBOX/link"
assert_contains "works through a symlink" "Usage: rsdev" "$("$SANDBOX/link" help)"
assert_fail "unknown command" rsdev nonsense
assert_contains "unknown command shows usage" "Usage: rsdev" "$(rsdev nonsense 2>&1)"
assert_fail "no command" rsdev
report
