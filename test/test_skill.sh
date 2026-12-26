#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common state manifest dotenv
rsdev setup >/dev/null 2>&1
source="$RSDEV_ROOT/ai/skills/rsdev"
fixture_app demo; dir="$RSDEV_PROJECTS/demo"
claude="$dir/.claude/skills/rsdev"; agents="$dir/.agents/skills/rsdev"
mkdir -p "$dir/.agents/skills/ai-sdk"; echo theirs > "$dir/.agents/skills/ai-sdk/SKILL.md"

assert_ok "init" rsdev init demo
assert_ok "gives Claude Code the skill" diff -r "$source" "$claude"
assert_ok "and other agents" diff -r "$source" "$agents"
assert_eq "the app's own skills stay" theirs "$(cat "$dir/.agents/skills/ai-sdk/SKILL.md")"

echo "my edit" >> "$claude/SKILL.md"; echo note > "$claude/notes.md"
assert_ok "init again" rsdev init demo
assert_contains "keeps edits" "my edit" "$(cat "$claude/SKILL.md")"

fixture_app two; rsdev init two >/dev/null 2>&1; echo old > "$RSDEV_PROJECTS/two/.agents/skills/rsdev/SKILL.md"
fixture_app stranger
assert_fail "skill: unknown app" rsdev skill stranger
assert_fail "skill: too many names" rsdev skill demo two
assert_ok "refresh one app" rsdev skill demo
assert_ok "gets the current text" cmp "$source/SKILL.md" "$claude/SKILL.md"
assert_eq "keeps other files" note "$(cat "$claude/notes.md")"
assert_eq "leaves other apps alone" old "$(cat "$RSDEV_PROJECTS/two/.agents/skills/rsdev/SKILL.md")"
rm -r "${agents:?}"; echo old > "$claude/SKILL.md"
mv "$RSDEV_PROJECTS/two" "$RSDEV_PROJECTS/moved"; fixture_app three; rsdev init three >/dev/null 2>&1; echo old > "$RSDEV_PROJECTS/three/.claude/skills/rsdev/SKILL.md"
out="$(rsdev skill 2>&1)"; rc=$?
assert_eq "refresh every app" 0 "$rc"
assert_ok "replaces old text" cmp "$source/SKILL.md" "$claude/SKILL.md"
assert_ok "and puts back a missing copy" cmp "$source/SKILL.md" "$agents/SKILL.md"
assert_ok "in each app" cmp "$source/SKILL.md" "$RSDEV_PROJECTS/three/.claude/skills/rsdev/SKILL.md"
assert_contains "an app whose folder is gone is skipped" "two" "$out"
assert_fail "and not made again" test -e "$RSDEV_PROJECTS/two"

# Every command the skill names exists.
while read -r _ c; do
  assert_contains "the skill's 'rsdev $c' is a command" "$c" "$(sed -n 's/^  \(setup|.*\)) "cmd_.*/\1/p' "$RSDEV_ROOT/bin/rsdev" | tr '|' '\n' | grep -x "$c")"
done < <(grep -oE 'rsdev [a-z]+' "$source/SKILL.md" | sort -u)
report
