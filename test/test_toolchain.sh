#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common toolchain laravel
mkdir -p "$RSDEV_PROJECTS/demo" "$NVM_DIR/versions/node/"{v24.11.0,v20.19.6}/bin
# nvm fails under strict mode, as the real one does.
cat > "$NVM_DIR/nvm.sh" <<'N'
case "$-" in *e*|*u*) exit 9 ;; esac
nvm() { case "$2" in default) cat "$NVM_DIR/default" ;; 24*) echo v24.11.0 ;; 20) echo v20.19.6 ;; *) echo N/A; return 3 ;; esac; }
N
echo v22.21.1 > "$NVM_DIR/default"

set -euo pipefail
assert_eq "nvm's default" "$NVM_DIR/versions/node/v22.21.1/bin" "$(node_bin_dir demo)"
echo 24 > "$RSDEV_PROJECTS/demo/.nvmrc"
assert_eq ".nvmrc wins" "$NVM_DIR/versions/node/v24.11.0/bin" "$(node_bin_dir demo)"
echo 26.1.0 > "$RSDEV_PROJECTS/demo/.nvmrc"
assert_fail "version not installed" node_bin_dir demo
assert_contains "gives the command" "nvm install 26.1.0" "$(node_bin_dir demo 2>&1 || true)"
echo 20 > "$RSDEV_PROJECTS/demo/.nvmrc"
assert_fail "version too old" node_bin_dir demo
assert_contains "says what is needed" "22.18+" "$(node_bin_dir demo 2>&1 || true)"
rm "$RSDEV_PROJECTS/demo/.nvmrc"

assert_eq "arguments survive" "a b|--help" "$(app_env_exec demo sh -c 'printf "%s|%s" "$1" "$2"' _ 'a b' --help)"
assert_eq "runs in the app" "$RSDEV_PROJECTS/demo" "$(app_env_exec demo pwd -P)"
assert_eq "private Rust" "$RSDEV_TOOLCHAIN/cargo $RSDEV_TOOLCHAIN/rustup" "$(app_env_exec demo sh -c 'echo "$CARGO_HOME $RUSTUP_HOME"')"
assert_eq "our laravel comes first" "$RSDEV_TOOLCHAIN/bin/laravel" "$(app_env_exec demo sh -c 'command -v laravel')"
assert_eq "exit code passes through" 7 "$(rc=0; (app_env_exec demo sh -c 'exit 7') || rc=$?; echo $rc)"
assert_fail "missing app" app_env_exec nope true
assert_contains "pass-through keeps --yes and --help" "laravel args: --yes --help" "$(rsdev laravel demo --yes --help)"
assert_fail "rsdev env for a missing app" rsdev env nope
assert_contains "rsdev env" "export CARGO_HOME=\"$RSDEV_TOOLCHAIN/cargo\"" "$(rsdev env demo)"

# Laravel CLI download
curl() { local out; while [ $# -gt 0 ]; do [ "$1" != -o ] || out="$2"; shift; done; cp "$SANDBOX/download" "$out"; }
mkdir "$SANDBOX/pkg"; printf '#!/bin/sh\necho "Laravel CLI 0.5.5"\n' > "$SANDBOX/pkg/laravel"; chmod +x "$SANDBOX/pkg/laravel"
tar -cJf "$SANDBOX/download" -C "$SANDBOX" pkg
: > "$SANDBOX/marker"; before="$(cat "$RSDEV_TOOLCHAIN/bin/laravel")"
laravel_cli_install
assert_eq "right version is not downloaded again" "$before" "$(cat "$RSDEV_TOOLCHAIN/bin/laravel")"
rm "$RSDEV_TOOLCHAIN/bin/laravel"
assert_fail "wrong checksum aborts" laravel_cli_install
assert_fail "and installs nothing" test -e "$RSDEV_TOOLCHAIN/bin/laravel"
LARAVEL_CLI_SHA256="$(shasum -a 256 < "$SANDBOX/download" | cut -d' ' -f1)"
assert_ok "right checksum installs" laravel_cli_install
assert_eq "installed" "Laravel CLI 0.5.5" "$("$RSDEV_TOOLCHAIN/bin/laravel" --version)"
assert_eq "download folder is cleaned up" "" "$(ls "$RSDEV_VAR/tmp")"
report
