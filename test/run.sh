#!/bin/bash
# Run the unit tests, each file in its own process, four at a time.
#   ./test/run.sh            all of them
#   ./test/run.sh manifest   only files whose name contains "manifest"
set -uo pipefail
HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RSDEV_ROOT="$(cd -P "$HERE/.." && pwd)"; export RSDEV_ROOT

out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
files=()
for f in "$HERE"/test_*"${1:-}"*.sh; do [ -f "$f" ] && files+=("$f"); done
[ "${#files[@]}" -gt 0 ] || { echo "no test file matches '${1:-}'" >&2; exit 1; }

printf '%s\0' "${files[@]}" | OUT="$out" xargs -0 -n1 -P4 /bin/bash -c \
  '/bin/bash "$1" > "$OUT/$(basename "$1").txt" 2>&1 </dev/null; echo "$?" > "$OUT/$(basename "$1").rc"' _

passed=0; failed=0
for f in "${files[@]}"; do
  name="$(basename "$f")"; rc="$(cat "$out/$name.rc")"
  tally="$(grep '^__TALLY__ ' "$out/$name.txt" | tail -1)"
  read -r _ p n <<< "${tally:-x 0 0}"
  passed=$((passed + p)); failed=$((failed + n))
  if [ "$rc" != 0 ] || [ -z "$tally" ]; then
    failed=$((failed + 1)); printf 'CRASH %s (exit %s)\n' "$name" "$rc"; tail -20 "$out/$name.txt"
  elif [ "$n" -gt 0 ]; then printf 'FAIL  %s: %s of %s\n' "$name" "$n" "$((p + n))"; grep -v '^__TALLY__' "$out/$name.txt"
  else printf 'ok    %s: %s\n' "$name" "$p"; fi
done
printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" = 0 ]
