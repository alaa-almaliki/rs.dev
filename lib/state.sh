#!/bin/bash
# What rs.dev remembers about each app, in var/apps/<app>: ports, password, registration.
RSDEV_STATE="$RSDEV_VAR/apps"
: "${RSDEV_FIRST_APP_PORT:=30100}"
RSDEV_PORTS_PER_APP=10

state_get() { # <app> <KEY>; empty if unknown
  [ -f "$RSDEV_STATE/$1" ] || return 0
  KEY="$2" awk 'index($0, ENVIRON["KEY"] "=") == 1 {print substr($0, length(ENVIRON["KEY"]) + 2); exit}' "$RSDEV_STATE/$1"
}

_state_set() {
  local tmp
  if grep -qxF "$2=$3" "$RSDEV_STATE/$1"; then return 0; fi
  tmp="$(mktemp "$RSDEV_STATE/.tmp.XXXXXX")" # mktemp makes it mode 600
  { grep -v "^$2=" "$RSDEV_STATE/$1" || true; printf '%s=%s\n' "$2" "$3"; } > "$tmp"
  mv "$tmp" "$RSDEV_STATE/$1"
}
state_set() { with_lock state _state_set "$@"; }

_state_allocate() {
  [ ! -f "$RSDEV_STATE/$1" ] || return 0
  local index=0 port tmp
  while :; do
    port=$((RSDEV_FIRST_APP_PORT + index * RSDEV_PORTS_PER_APP))
    [ "$port" -lt 65000 ] || die "no free ports left"
    if ! grep -qsx "INDEX=$index" "$RSDEV_STATE"/* && [ -z "$(port_owner "$port")" ] && [ -z "$(port_owner $((port + 1)))" ]; then break; fi
    index=$((index + 1))
  done
  tmp="$(mktemp "$RSDEV_STATE/.tmp.XXXXXX")"
  cat > "$tmp" <<STATE
INDEX=$index
SERVER_PORT=$port
VITE_PORT=$((port + 1))
DB_PASSWORD=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
DB_MANAGED=0
REGISTERED=0
STATE
  mv "$tmp" "$RSDEV_STATE/$1"
}
# Give an app its ports and password, once. They stay the same from then on.
state_allocate() { mkdir -p "$RSDEV_STATE"; with_lock state _state_allocate "$1"; }

state_apps() { # registered apps, one per line
  local f
  for f in "$RSDEV_STATE"/*; do
    if [ -f "$f" ] && grep -qx 'REGISTERED=1' "$f"; then basename "$f"; fi
  done
}
