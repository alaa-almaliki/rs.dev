#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common dotenv
env="$SANDBOX/.env"

printf '# note\nAPP_NAME="A & B"\nAPP_URL=http://localhost:8000\nX=1#2' > "$env"; chmod 640 "$env"
dotenv_set "$env" APP_URL https://demo.rs.test
dotenv_set "$env" SERVER_PORT 30100
assert_eq "only those lines change" \
  "$(printf '# note\nAPP_NAME="A & B"\nAPP_URL=https://demo.rs.test\nX=1#2\nSERVER_PORT=30100')" "$(cat "$env")"
assert_eq "mode is preserved" 640 "$(stat -f %Lp "$env")"

touch -t 202001010000 "$env"; before="$(stat -f '%m %i' "$env")"
dotenv_set "$env" APP_URL https://demo.rs.test
assert_eq "same value leaves the file untouched" "$before" "$(stat -f '%m %i' "$env")"

printf 'A=1\nB=2' > "$env"; dotenv_set "$env" B 3
assert_eq "no final newline is kept" "$(printf 'A=1\nB=3'; echo '|')" "$(cat "$env"; echo '|')"

printf '# APP_URL=commented\nMY_APP_URL=x\nAPP_URL_2=y\n' > "$env"
assert_eq "commented key is not the key" "" "$(dotenv_get "$env" APP_URL)"
dotenv_set "$env" APP_URL z
assert_eq "similar keys untouched" $'# APP_URL=commented\nMY_APP_URL=x\nAPP_URL_2=y\nAPP_URL=z' "$(cat "$env")"

for v in 'p&a/s\s' 'has space' 'a#b' 'x $HOME' 'say "hi"' ''; do
  dotenv_set "$env" DB_PASS "$v"
  assert_eq "round trip: $v" "$v" "$(dotenv_get "$env" DB_PASS)"
done
assert_fail "a single quote or newline is refused" dotenv_set "$env" DB_PASS "it's"
assert_fail "newline refused" dotenv_set "$env" DB_PASS $'a\nb'

printf 'export A="q v" # c\nB=plain # c\nC = spaced\nD=first\nD=second\n' > "$env"
assert_eq "export, quotes, comment" "q v" "$(dotenv_get "$env" A)"
assert_eq "plain with comment" plain "$(dotenv_get "$env" B)"
assert_eq "spaces around =" spaced "$(dotenv_get "$env" C)"
assert_eq "first definition wins" first "$(dotenv_get "$env" D)"
dotenv_set "$env" D third
assert_eq "every definition is set" 2 "$(grep -c '^D=third$' "$env")"

printf 'A=\xff\xfe\n' > "$env"; dotenv_set "$env" B 1
assert_eq "bytes that aren't UTF-8 survive" "$(printf 'A=\xff\xfe\nB=1\n' | shasum)" "$(shasum < "$env")"
mv "$env" "$SANDBOX/real"; ln -s "$SANDBOX/real" "$env"; dotenv_set "$env" B 2
assert_ok "a symlinked .env stays a symlink" test -L "$env"
assert_eq "and its target changes" 2 "$(dotenv_get "$SANDBOX/real" B)"
assert_eq "no temp files" "" "$(find "$SANDBOX" -maxdepth 1 -name '*.rsdev*')"
assert_eq "missing file reads as empty" "" "$(dotenv_get "$SANDBOX/none" A)"
report
