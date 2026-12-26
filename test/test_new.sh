#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
# These apps really listen, so keep them off the ports of the owner's running apps.
RSDEV_FIRST_APP_PORT="$(perl -MIO::Socket::INET -e 'for (1..200) { my $b = 40000 + 10 * int(rand(800)); my @s = grep { $_ } map { IO::Socket::INET->new(Listen=>1, LocalAddr=>"127.0.0.1", LocalPort=>$b + $_) } 0,1,10,11,20,21; if (@s == 6) { print $b; exit } }')"
export RSDEV_FIRST_APP_PORT
rsdev_load common state manifest dotenv laravel
fixtures="$RSDEV_ROOT/test/fixtures"
trust='            middleware.trust_proxies(["127.0.0.1"]);'

# The trust line
f="$SANDBOX/app.rs"; cp "$fixtures/app.rs" "$f"
assert_ok "adds the trust line" laravel_add_trust_proxy "$f"
assert_eq "directly after with_middleware" "$trust" "$(grep -A1 -F '.with_middleware(|middleware, _| {' "$f" | tail -1)"
assert_eq "and changes nothing else" "> $trust" "$(diff "$fixtures/app.rs" "$f" | grep '^[<>]')"
before="$(stat -f '%m %i' "$f")$(cat "$f")"
assert_ok "a second run" laravel_add_trust_proxy "$f"
assert_eq "changes nothing" "$before" "$(stat -f '%m %i' "$f")$(cat "$f")"
sed 's/|middleware, _|/|m, _|/' "$fixtures/app.rs" > "$f"; before="$(cat "$f")"
out="$(laravel_add_trust_proxy "$f" 2>&1)"
assert_eq "an unfamiliar file is left alone" "$before" "$(cat "$f")"
assert_contains "and the line is printed" 'middleware.trust_proxies(["127.0.0.1"]);' "$out"
{ cat "$fixtures/app.rs"; echo '        .with_middleware(|middleware, _| {'; } > "$f"; before="$(cat "$f")"
out="$(laravel_add_trust_proxy "$f" 2>&1)"
assert_eq "found twice: left alone" "$before" "$(cat "$f")"
assert_contains "found twice: the line is printed" 'middleware.trust_proxies' "$out"

# A laravel that creates the fixture app, and notes how it was called
cat > "$RSDEV_TOOLCHAIN/bin/laravel" <<'L'
#!/bin/bash
[ "$*" != --version ] || { echo "Laravel CLI 0.5.5"; exit; }
echo "$PWD: laravel $*" >> "$STUB_LOG"
case "$1" in
  new) mkdir -p "$HOME/.laravel"; echo 0.5.5 > "$HOME/.laravel/latest-version" # as the real one does
    env > "$STUB_STATE/new-env"
    mkdir "$2"
    [ ! -e "$STUB_STATE/new-bad" ] || { echo "no network"; exit 1; }
    f="$RSDEV_ROOT/test/fixtures"; mkdir "$2/src"
    cp "$f/env.example" "$2/.env"; cp "$f/app.rs" "$2/src/"; cp "$f/Cargo.toml" "$2/"
    [ ! -e "$STUB_STATE/new-git" ] || { mkdir "$2/.git"; echo theirs > "$2/.git/mark"; } ;;
  migrate) [ ! -e "$STUB_STATE/migrate-bad" ] || { echo "migration broke"; exit 1; } ;;
esac
L
# npm listens on the port the process was given
cat > "$NVM_DIR/versions/node/v22.21.1/bin/npm" <<'N'
#!/bin/bash
case "$2" in
  dev:server) port="$(sed -n 's/^SERVER_PORT=//p' "$PWD/.env")" ;;
  dev:vite) while [ $# -gt 0 ]; do [ "$1" != --port ] || port="$2"; shift; done ;;
  *) exec sleep 300 ;;
esac
exec perl -MIO::Socket::INET -e 'my $s = IO::Socket::INET->new(Listen=>5, ReuseAddr=>1, LocalAddr=>"127.0.0.1", LocalPort=>$ARGV[0]) or die; while (my $c = $s->accept) { close $c }' "$port"
N
chmod +x "$NVM_DIR/versions/node/v22.21.1/bin/npm"
export RSDEV_STOP_WAIT=4
trap 'for a in shop repo; do rsdev down $a; done >/dev/null 2>&1; rm -rf "${SANDBOX:?}"' EXIT

assert_fail "needs setup first" rsdev new shop
assert_fail "and creates nothing" test -e "$RSDEV_PROJECTS/shop"
rsdev setup >/dev/null 2>&1
assert_fail "bad name" rsdev new Shop_1
assert_fail "no name" rsdev new
assert_fail "extra argument" rsdev new shop --react

mkdir "$RSDEV_PROJECTS/taken"; echo mine > "$RSDEV_PROJECTS/taken/file"; : > "$STUB_LOG"
out="$(rsdev new taken 2>&1)"; rc=$?
assert_eq "existing folder fails" 1 "$rc"
assert_contains "suggests init" "rsdev init taken" "$out"
assert_eq "changes nothing" "file" "$(ls -A "$RSDEV_PROJECTS/taken")"
assert_lacks "does not run laravel" "laravel new" "$(calls)"

touch "$STUB_STATE/new-bad"
out="$(rsdev new broken 2>&1)"; rc=$?
assert_eq "a failed laravel new fails" 1 "$rc"
assert_ok "its partial folder stays" test -d "$RSDEV_PROJECTS/broken"
assert_contains "and is named" "$RSDEV_PROJECTS/broken" "$out"
assert_fail "nothing is registered" test -e "$RSDEV_VAR/apps/broken"
rm "$STUB_STATE/new-bad"

touch "$STUB_STATE/migrate-bad"; : > "$STUB_LOG"
out="$(rsdev new shop 2>&1)"; rc=$?
assert_eq "a failed migration fails" 1 "$rc"
assert_contains "laravel new runs in projects/" "$RSDEV_PROJECTS: laravel new shop --rust" "$(calls)"
assert_contains "gives the command to retry" "rsdev laravel shop migrate" "$out"
assert_eq "the app stays registered" 1 "$(state_get shop REGISTERED)"
assert_contains "and is not started" "stopped" "$(rsdev status 2>&1 | grep -A1 shop.rs.test)"
assert_eq "nothing is written to the home folder" "" "$(ls -A "$HOME")"
assert_contains "the CLI never offers to update itself" "LARAVEL_CLI_UPDATE_ATTEMPTED=1" "$(cat "$STUB_STATE/new-env")"
assert_contains "npm keeps the owner's settings" "npm_config_userconfig=$HOME/.npmrc" "$(cat "$STUB_STATE/new-env")"
assert_ok "git repository" test -d "$RSDEV_PROJECTS/shop/.git"
assert_eq "nothing is committed" "" "$(git -C "$RSDEV_PROJECTS/shop" log --oneline 2>/dev/null)"
assert_contains "trusts nginx" "$trust" "$(cat "$RSDEV_PROJECTS/shop/src/app.rs")"
rm "$STUB_STATE/migrate-bad"

touch "$STUB_STATE/new-git"; : > "$STUB_LOG"
out="$(rsdev new repo 2>&1)"; rc=$?
assert_eq "new" 0 "$rc"
assert_contains "ends with the URL" "https://repo.rs.test" "$(printf '%s\n' "$out" | tail -1)"
assert_lacks "no list of steps left to do" "Next:" "$out"
assert_lacks "no advice about the trust line" "In src/app.rs" "$out"
assert_eq "on the test's own ports" $((RSDEV_FIRST_APP_PORT + 10)) "$(state_get repo SERVER_PORT)"
assert_ok "away from real apps" test "$(state_get repo SERVER_PORT)" -ge 40000
assert_eq "migrates once, in the app" 1 "$(calls | grep -c "$RSDEV_PROJECTS/repo: laravel migrate")"
assert_eq "an existing .git is kept" theirs "$(cat "$RSDEV_PROJECTS/repo/.git/mark")"
assert_contains "the server runs" "running" "$(rsdev status 2>&1 | grep -A1 repo.rs.test | tail -1)"
rsdev down repo >/dev/null 2>&1

# An earlier app of the same name left its database
mv "$RSDEV_PROJECTS/repo" "$SANDBOX/old"
out="$(rsdev new repo 2>&1)"
assert_contains "says the old database is used again" "rsdev db repo reset" "$out"
rsdev down repo >/dev/null 2>&1
report
