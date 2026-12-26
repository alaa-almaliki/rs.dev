#!/bin/bash
# What launchd runs for one app process: run-process.sh <app> <server|queue|vite>
set -euo pipefail
RSDEV_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export RSDEV_ROOT
for module in common state toolchain laravel; do . "$RSDEV_ROOT/lib/$module.sh"; done

# launchd gives a minimal PATH. Homebrew goes last: some crates need its tools to build.
export PATH="$PATH:/opt/homebrew/bin"
laravel_process_exec "$1" "$2"
