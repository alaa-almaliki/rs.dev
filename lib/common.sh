#!/bin/bash
# Paths, versions, logging and helpers shared by every module. Runs on macOS's bash 3.2.
: "${RSDEV_ROOT:?set by bin/rsdev}"

RSDEV_TEMPLATES="$RSDEV_ROOT/templates"
: "${RSDEV_ETC:=$RSDEV_ROOT/etc}"
: "${RSDEV_CERTS:=$RSDEV_ROOT/certs}"
: "${RSDEV_VAR:=$RSDEV_ROOT/var}"
: "${RSDEV_PROJECTS:=$RSDEV_ROOT/projects}"
: "${RSDEV_TOOLCHAIN:=$RSDEV_ROOT/toolchain}"
# Everything rs.dev writes outside its own folder goes to one of these three.
: "${RSDEV_RESOLVER_DIR:=/etc/resolver}"
: "${RSDEV_LAUNCHDAEMONS:=/Library/LaunchDaemons}"
: "${RSDEV_LAUNCHAGENTS:=$HOME/Library/LaunchAgents}"

RSDEV_LOG="$RSDEV_VAR/log"
RSDEV_RUN="$RSDEV_VAR/run"
RSDEV_DOMAIN=rs.test
RSDEV_ADDRESS=127.0.0.2
RSDEV_HTTP_PORT=80
RSDEV_HTTPS_PORT=443
RSDEV_DNS_PORT=5356
RSDEV_POSTGRES_PORT=30000
RSDEV_REDIS_PORT=30001

if [ -t 1 ]; then _red=$'\033[31m' _green=$'\033[32m' _yellow=$'\033[33m' _blue=$'\033[34m' _off=$'\033[0m'
else _red='' _green='' _yellow='' _blue='' _off=''; fi
log()  { printf '%s==>%s %s\n' "$_blue" "$_off" "$*"; }
ok()   { printf '%s ok %s %s\n' "$_green" "$_off" "$*"; }
warn() { printf '%swarn%s %s\n' "$_yellow" "$_off" "$*" >&2; }
err()  { printf '%serr %s %s\n' "$_red" "$_off" "$*" >&2; }
step() { printf '  - %s\n' "$*"; }
die()  { err "$*"; exit 1; }

# True for --yes. False when there is nobody to ask.
confirm() {
  [ "${RSDEV_YES:-0}" != 1 ] || return 0
  if [ ! -t 0 ]; then err "$1 Not confirmed: add --yes to run this without a terminal."; return 1; fi
  local reply
  read -r -p "$1 [y/N] " reply
  case "$reply" in [Yy]|[Yy]es) return 0 ;; *) return 1 ;; esac
}

wait_for() { # <seconds> <command...>
  local n="$1"; shift
  while ! "$@" >/dev/null 2>&1; do
    n=$((n - 1)); [ "$n" -gt 0 ] || return 1
    sleep 1
  done
}

# Replace each {{KEY}} with the variable KEY. An unset KEY is an error.
# Sets RENDER_CHANGED to yes or no, and leaves an unchanged file untouched.
render() { # <template> <out>
  local rest out='' key tmp
  rest="$(cat "$1"; printf x)" || return 1
  rest="${rest%x}"
  while [[ "$rest" =~ \{\{([A-Z_]+)\}\} ]]; do
    key="${BASH_REMATCH[1]}"
    if [ -z "${!key+set}" ]; then err "$1: {{$key}} has no value"; return 1; fi
    out="$out${rest%%"{{$key}}"*}${!key}"
    rest="${rest#*"{{$key}}"}"
  done
  tmp="$(mktemp "$2.XXXXXX")" || return 1
  printf '%s' "$out$rest" > "$tmp"
  if cmp -s "$tmp" "$2"; then rm -f "$tmp"; RENDER_CHANGED=no
  else chmod 644 "$tmp"; mv "$tmp" "$2"; RENDER_CHANGED=yes; fi
}

# Run a command while holding a lock. shlock takes over a lock whose owner has died.
with_lock() ( # <name> <command...>
  file="$RSDEV_VAR/lock/$1"; shift
  mkdir -p "$RSDEV_VAR/lock"
  tries=0
  until /usr/bin/shlock -f "$file" -p "$$"; do
    tries=$((tries + 1))
    [ "$tries" -lt 1200 ] || die "another rsdev command has held $file for 2 minutes"
    sleep 0.1
  done
  trap 'rm -f "$file"' EXIT
  "$@"
)

require_app_name() {
  local LC_ALL=C
  [ -n "${1-}" ] || die "which app? Give its name."
  [ "${#1}" -le 40 ] || die "app name '$1' is longer than 40 characters"
  case "$1" in
    -*|*-|*[!a-z0-9-]*) die "'$1' is not a valid app name: use lowercase letters, numbers and hyphens" ;;
  esac
}
app_dir()   { printf '%s' "$RSDEV_PROJECTS/$1"; }
app_ident() { printf 'app_%s' "${1//-/_}"; } # database and role name

# The program listening on a port, "unknown" if macOS won't say, or empty if the port is free.
port_owner() {
  local name
  name="$(lsof -nP -iTCP:"$1" -sTCP:LISTEN -Fc 2>/dev/null | sed -n 's/^c//p' | head -1)"
  if [ -z "$name" ] && netstat -an -p tcp | awk -v p="[.]$1\$" '$NF == "LISTEN" && $4 ~ p {f = 1} END {exit !f}'; then
    name=unknown
  fi
  printf '%s' "$name"
}
