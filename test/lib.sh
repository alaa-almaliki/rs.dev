#!/bin/bash
# Assertions and a sandbox for the unit tests. End each test file with `report`.
: "${RSDEV_ROOT:?run through test/run.sh}"
export RSDEV_ROOT

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); [ -z "${RSDEV_TEST_VERBOSE:-}" ] || printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; }

assert_eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "$2" "$3"; fi; }
# Commands run in a subshell, so `die` can't end the test file.
assert_ok() { local d="$1" o; shift; if o="$( ("$@") 2>&1 )"; then pass "$d"; else fail "$d" "success" "exit nonzero: $o"; fi; }
assert_fail() { local d="$1"; shift; if ("$@") >/dev/null 2>&1; then fail "$d" "exit nonzero" "exit 0"; else pass "$d"; fi; }
assert_contains() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1" "contains: $2" "$3" ;; esac; }
assert_lacks() { case "$3" in *"$2"*) fail "$1" "does not contain: $2" "$3" ;; *) pass "$1" ;; esac; }

rsdev_load() { local m; for m in "$@"; do . "$RSDEV_ROOT/lib/$m.sh"; done; }

# Point every path rs.dev writes to at a temp folder, and put the stubs first on PATH.
sandbox() {
  SANDBOX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rsdev-test.XXXXXX")" && pwd -P)"
  trap 'rm -rf "${SANDBOX:?}"' EXIT
  export SANDBOX STUB_LOG="$SANDBOX/calls.log" STUB_STATE="$SANDBOX/state" HOME="$SANDBOX/home"
  export RSDEV_ETC="$SANDBOX/etc" RSDEV_CERTS="$SANDBOX/certs" RSDEV_VAR="$SANDBOX/var"
  export RSDEV_PROJECTS="$SANDBOX/projects" RSDEV_TOOLCHAIN="$SANDBOX/toolchain"
  export RSDEV_RESOLVER_DIR="$SANDBOX/resolver" RSDEV_LAUNCHDAEMONS="$SANDBOX/LaunchDaemons"
  export RSDEV_LAUNCHAGENTS="$SANDBOX/LaunchAgents" NVM_DIR="$SANDBOX/nvm"
  mkdir -p "$STUB_STATE" "$HOME" "$RSDEV_PROJECTS" "$RSDEV_RESOLVER_DIR" "$RSDEV_LAUNCHDAEMONS" \
    "$RSDEV_LAUNCHAGENTS" "$NVM_DIR/versions/node/v22.21.1/bin"
  : > "$STUB_LOG"
  echo 'nvm() { echo v22.21.1; }' > "$NVM_DIR/nvm.sh"
  mkdir -p "$STUB_STATE/ca"; : > "$STUB_STATE/ca/rootCA.pem"
  # A toolchain that already looks installed, so nothing is downloaded.
  local rust="$RSDEV_TOOLCHAIN/rustup/toolchains/1.100.1-aarch64-apple-darwin/bin"
  mkdir -p "$RSDEV_TOOLCHAIN/bin" "$rust"
  printf '#!/bin/sh\n[ "$1" = --version ] && [ $# = 1 ] && echo "Laravel CLI 0.5.5" || echo "laravel args: $*"\n' > "$RSDEV_TOOLCHAIN/bin/laravel"
  printf '#!/bin/sh\necho "rustc 1.100.1 (stub)"\n' > "$rust/rustc"
  chmod +x "$RSDEV_TOOLCHAIN/bin/laravel" "$rust/rustc"
  mkdir -p "$RSDEV_TOOLCHAIN/cargo/bin"; ln -s "$rust/rustc" "$RSDEV_TOOLCHAIN/cargo/bin/rustc"
  export PATH="$RSDEV_ROOT/test/stubs:$PATH"
}

rsdev() { "$RSDEV_ROOT/bin/rsdev" "$@"; }
report() { printf '__TALLY__ %d %d\n' "$PASS" "$FAIL"; }

# Make projects/<app> from files a real `laravel new --rust` generated.
fixture_app() { # <app>
  local dir="$RSDEV_PROJECTS/$1" f="$RSDEV_ROOT/test/fixtures"
  mkdir -p "$dir/src"
  cp "$f/env.example" "$dir/.env.example"; cp "$f/env.example" "$dir/.env"
  cp "$f/app.rs" "$dir/src/app.rs"; cp "$f/Cargo.toml" "$dir/Cargo.toml"
}
calls() { cat "$STUB_LOG"; }
