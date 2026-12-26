#!/bin/bash
# The shared containers. They run only while an app that uses them is running.
RSDEV_COMPOSE="$RSDEV_ETC/docker/compose.yml"
RSDEV_SERVICES="postgres redis"

_postgres_password() { # made once, then kept with the data it belongs to
  local file="$RSDEV_VAR/postgres-password"
  if [ ! -s "$file" ]; then
    mkdir -p "$RSDEV_VAR"
    ( umask 077; od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > "$file" )
  fi
  cat "$file"
}

_compose() {
  RSDEV_POSTGRES_PASSWORD="$(_postgres_password)" docker compose -p rsdev -f "$RSDEV_COMPOSE" "$@"
}

_compose_render() {
  local POSTGRES_PORT="$RSDEV_POSTGRES_PORT" REDIS_PORT="$RSDEV_REDIS_PORT" REDIS_DATABASES="$RSDEV_REDIS_DATABASES"
  mkdir -p "$(dirname "$RSDEV_COMPOSE")"
  render "$RSDEV_TEMPLATES/docker/compose.yml.tmpl" "$RSDEV_COMPOSE"
}

service_up() { # postgres|redis
  local out
  _compose_render
  out="$(_compose up -d --wait --wait-timeout 60 "$1" 2>&1)" || { err "$1 did not start: $out"; return 1; }
}
service_down() { # postgres|redis
  local out
  [ -f "$RSDEV_COMPOSE" ] || return 0
  _compose_render # it may be from an older rs.dev that lacks this service
  out="$(_compose stop "$1" 2>&1)" || { err "$1 did not stop: $out"; return 1; }
}

# While a command uses services, a note in this folder says so: when the command
# started, then one service per line. Nothing stops a service that a live command uses.
RSDEV_SERVICE_USERS="$RSDEV_VAR/service-users"
_started() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null; }

_services_claim() { # <service...>
  local service
  for service in "$@"; do service_up "$service" || return 1; done
  mkdir -p "$RSDEV_SERVICE_USERS"
  { _started "$$"; printf '%s\n' "$@"; } > "$RSDEV_SERVICE_USERS/$$"
}
_services_release() { rm -f "${RSDEV_SERVICE_USERS:?}/$$"; services_stop_unused; }

_service_claimed() { # <service>
  local note
  for note in "$RSDEV_SERVICE_USERS"/*; do
    [ -f "$note" ] || continue
    # The start time tells a live command from another program that got its old number.
    if [ "$(head -1 "$note")" != "$(_started "$(basename "$note")")" ]; then rm -f "$note"; continue; fi
    if grep -qx "$1" "$note"; then return 0; fi
  done
  return 1
}

# Run something that needs services, then stop those that nothing else uses.
with_services() { # "<service...>" <command...>
  local rc=0
  # shellcheck disable=SC2086  # one word per service
  with_lock services _services_claim $1 || return 1
  shift
  trap : INT # Ctrl-C ends the command, then the clean-up below still runs
  ( "$@" ) || rc=$?
  trap - INT
  with_lock services _services_release || true
  return "$rc"
}

# Redis has numbered databases instead of named ones. Each app gets two, from its index.
RSDEV_REDIS_DATABASES=256
redis_databases() { # <app>: "<data> <cache>"
  local first; first=$(($(state_get "$1" INDEX) * 2))
  [ "$first" -lt "$RSDEV_REDIS_DATABASES" ] || { err "Redis has room for $((RSDEV_REDIS_DATABASES / 2)) apps, and $1 is past that. Turn it off in $(manifest_file "$1")"; return 1; }
  echo "$first $((first + 1))"
}
redis_clear() { # <app>
  local databases n
  databases="$(redis_databases "$1" 2>/dev/null)" || return 0 # never had any
  for n in $databases; do _compose exec -T redis redis-cli -n "$n" FLUSHDB </dev/null >/dev/null || return 1; done
}

# Stop each service that no running app uses. When in doubt, a service stays up.
services_stop_unused() {
  local service app rc uses
  for service in $RSDEV_SERVICES; do
    if _service_claimed "$service"; then continue; fi
    for app in $(state_apps); do
      rc=0; app_running "$app" || rc=$?
      [ "$rc" != 1 ] || continue
      uses="$(app_services "$app")" || continue 2
      if printf '%s\n' "$uses" | grep -qx "$service"; then continue 2; fi
    done
    service_down "$service"
  done
}

services_remove() { # <purge: yes|no>
  if ! docker info >/dev/null 2>&1; then
    [ "$1" = no ] || return 1
    warn "Docker isn't running, so rs.dev's stopped containers stay until the next teardown"
    return 0
  fi
  docker compose -p rsdev down >/dev/null 2>&1 || warn "could not remove rs.dev's containers"
  [ "$1" = yes ] || return 0
  local volume
  for volume in rsdev_postgres rsdev_redis; do
    if docker volume inspect "$volume" >/dev/null 2>&1; then
      docker volume rm "$volume" >/dev/null || return 1
    fi
  done
  rm -f "${RSDEV_VAR:?}/postgres-password"
}
