#!/bin/bash
# Start, stop and watch an app's processes. launchd runs them from job files in var/,
# so nothing starts at login.
: "${RSDEV_STOP_WAIT:=25}"   # seconds down waits before killing what is left
RSDEV_START_WAIT=600         # seconds up waits for the first build
RSDEV_PROCESSES="server queue vite"

_label() { printf 'dev.rs.app.%s.%s' "$1" "$2"; }
_log_file() { printf '%s/%s/%s.log' "$RSDEV_LOG" "$1" "$2"; }

app_processes() { # <app>: the ones its manifest turns on
  local queue vite
  queue="$(manifest_get "$1" queue)" && vite="$(manifest_get "$1" vite)" || return 1
  echo server
  [ "$queue" = false ] || echo queue
  [ "$vite" = false ] || echo vite
}

# 0 if any process runs, 1 if none does, 2 if launchd won't say.
app_running() { # <app>
  local process out rc
  for process in $RSDEV_PROCESSES; do
    rc=0; out="$(launchctl print "$_gui/$(_label "$1" "$process")" 2>/dev/null)" || rc=$?
    case "$rc" in 0) ;; 113) continue ;; *) return 2 ;; esac
    if printf '%s\n' "$out" | grep -q '^	pid = '; then return 0; fi
  done
  return 1
}

_job_write() { # <app> <process>
  local APP="$1" PROCESS="$2" LABEL LOG RUNNER="$RSDEV_ROOT/lib/run-process.sh"
  LABEL="$(_label "$1" "$2")"; LOG="$(_log_file "$1" "$2")"
  render "$RSDEV_TEMPLATES/launchd/app.plist.tmpl" "$RSDEV_PLISTS/$LABEL.plist"
}

_check_free() { # <port> <app>
  local owner; owner="$(port_owner "$1")"
  [ -z "$owner" ] || die "port $1, which $2 needs, is used by $owner. Stop that program, then run: rsdev up $2"
}

_start_jobs() { # <app> <process...>
  local app="$1" process log; shift
  _app_services_up "$app" || return 1
  for process in "$@"; do
    log="$(_log_file "$app" "$process")"
    if [ -s "$log" ]; then mv "$log" "$log.1"; fi
    : > "$log"
    _job_write "$app" "$process"
    job_unload "$(_label "$app" "$process")" # it may be loaded, but have exited
    job_load "$(_label "$app" "$process")" "$RSDEV_PLISTS/$(_label "$app" "$process").plist"
  done
}

_wait_for_server() { # <app>
  local app="$1" log port label end=$((SECONDS + RSDEV_START_WAIT))
  log="$(_log_file "$app" server)"; port="$(state_get "$app" SERVER_PORT)"; label="$(_label "$app" server)"
  while ! nc -z 127.0.0.1 "$port" >/dev/null 2>&1; do
    if grep -q 'app crashed' "$log"; then
      tail -n 40 "$log" >&2
      err "$app failed to build or start. Fix the code and it tries again by itself. Follow it with: rsdev logs $app server"
      return 1
    fi
    if [ -z "$(job_pid "$label")" ]; then
      tail -n 40 "$log" >&2
      err "$app's server process ended. Its log is above"
      return 1
    fi
    [ "$SECONDS" -lt "$end" ] || { err "$app did not answer within 10 minutes. See: rsdev logs $app server"; return 1; }
    sleep 0.5
  done
}

cmd_up() { # <app>
  [ $# -le 1 ] || die "usage: rsdev up <app>"
  require_registered "${1-}"; require_setup
  local app="$1" process processes missing='' channel
  if ! address_exists || ! daemon_loaded dev.rs.nginx || ! job_loaded dev.rs.dnsmasq; then
    die "part of rs.dev isn't running. See: rsdev doctor. To repair it: rsdev setup"
  fi
  processes="$(app_processes "$app")" || exit 1
  laravel_notice_database "$app"
  for process in $processes; do
    if [ -z "$(job_pid "$(_label "$app" "$process")")" ]; then missing="$missing $process"; fi
  done
  if [ -z "$missing" ]; then ok "$app is already running at https://$app.$RSDEV_DOMAIN"; return 0; fi

  case "$missing" in *server*) _check_free "$(state_get "$app" SERVER_PORT)" "$app" ;; esac
  case "$missing" in *vite*) laravel_forget_vite "$app"; _check_free "$(state_get "$app" VITE_PORT)" "$app" ;; esac
  # Once, before several processes need it: this downloads the app's Rust version if it is missing.
  channel="$(app_env_exec "$app" rustc --version 2>&1)" || die "the Rust version $app asks for is not available: $channel"
  laravel_configure_env "$app" || die "could not update $app's .env"
  cert_issue "$app"
  vhost_add "$app" || exit 1

  mkdir -p "$RSDEV_LOG/$app" "$RSDEV_PLISTS"
  # shellcheck disable=SC2086  # one word per process
  with_lock services _start_jobs "$app" $missing || die "$app was not started"
  log "starting $app. The first build can take a few minutes: rsdev logs $app server"
  _wait_for_server "$app" || exit 1
  case "$processes" in *vite*)
    wait_for 30 _vite_answers "$app" || warn "Vite isn't answering, so styles and scripts won't load. See: rsdev logs $app vite" ;;
  esac
  ok "$app is running at https://$app.$RSDEV_DOMAIN"
}
_vite_answers() {
  local port; port="$(state_get "$1" VITE_PORT)"
  nc -z "$RSDEV_ADDRESS" "$port" || nc -z 127.0.0.1 "$port"
}

# "<pid> <start time>" for each given process and everything below it.
_process_tree() { # <pid...>
  LC_ALL=C ps -axo pid=,ppid=,lstart= | awk -v roots="$*" '
    { pid = $1; parent[pid] = $2; $1 = $2 = ""; sub(/^ +/, ""); started[pid] = $0 }
    END {
      n = split(roots, r, " "); for (i = 1; i <= n; i++) if (r[i] in started) keep[r[i]] = 1
      do { more = 0; for (p in parent) if (!(p in keep) && (parent[p] in keep)) { keep[p] = 1; more = 1 } } while (more)
      for (p in keep) print p, started[p]
    }'
}
# Those of the recorded processes that still run, matched by start time because
# macOS reuses process ids.
_still_running() { # recorded lines on stdin
  local now; now="$(LC_ALL=C ps -axo pid=,lstart= | awk '{p = $1; $1 = ""; sub(/^ +/, ""); print p, $0}')"
  NOW="$now" awk 'BEGIN { n = split(ENVIRON["NOW"], a, "\n"); for (i = 1; i <= n; i++) alive[a[i]] = 1 } $0 in alive'
}

app_stop() { # <app>
  local app="$1" process pid pids='' recorded alive end termed=no
  for process in $RSDEV_PROCESSES; do
    pid="$(job_pid "$(_label "$app" "$process")")"; pids="$pids $pid"
  done
  recorded="$(_process_tree "$pids")"
  for process in $RSDEV_PROCESSES; do job_unload "$(_label "$app" "$process")"; done

  end=$((SECONDS + RSDEV_STOP_WAIT))
  while :; do
    alive="$(printf '%s\n' "$recorded" | _still_running)"
    [ -n "$alive" ] || break
    # Anything they started since is theirs too.
    recorded="$(_process_tree "$(printf '%s\n' "$alive" | awk '{printf "%s ", $1}')")"
    if [ "$SECONDS" -ge "$end" ]; then
      printf '%s\n' "$recorded" | _still_running | awk '{print $1}' | xargs kill -KILL 2>/dev/null || true
      break
    elif [ "$termed" = no ] && [ "$SECONDS" -ge $((end - RSDEV_STOP_WAIT / 2)) ]; then
      # launchd only signalled the ones in each job's process group.
      printf '%s\n' "$alive" | awk '{print $1}' | xargs kill -TERM 2>/dev/null || true
      termed=yes
    fi
    sleep 0.2
  done
  for process in $RSDEV_PROCESSES; do rm -f "${RSDEV_PLISTS:?}/dev.rs.app.${app:?}.${process:?}.plist"; done
  laravel_forget_vite "$app"
}

cmd_down() { # <app>
  [ $# -le 1 ] || die "usage: rsdev down <app>"
  require_app_name "${1-}"
  [ -n "$(state_get "$1" INDEX)" ] || die "rs.dev doesn't know '$1'"
  local was=stopped rc=0
  app_running "$1" || rc=$?
  [ "$rc" = 1 ] || was=running
  app_stop "$1"
  with_lock services services_stop_unused || warn "a shared service could not be stopped"
  if [ "$was" = running ]; then ok "$1 is stopped"; else ok "$1 was not running"; fi
}

cmd_logs() { # <app> [server|queue|vite]
  require_app_name "${1-}"
  local app="$1" process="${2-}" files=() f
  case "$#:$process" in 1:|2:server|2:queue|2:vite) ;; *) die "usage: rsdev logs <app> [server|queue|vite]" ;; esac
  for f in ${process:-$RSDEV_PROCESSES}; do
    f="$(_log_file "$app" "$f")"
    if [ -f "$f" ]; then files+=("$f"); fi
  done
  [ "${#files[@]}" -gt 0 ] || die "no logs yet. Start the app with: rsdev up $app"
  tail -n 60 -F "${files[@]}"
}

_state_word() { if "$@"; then printf 'running'; else printf 'stopped'; fi; }

cmd_status() {
  [ $# -eq 0 ] || die "usage: rsdev status"
  local app process pid pids size kb any=no containers service
  for app in $(state_apps); do
    any=yes; pids=''
    printf '%s  https://%s.%s\n' "$app" "$app" "$RSDEV_DOMAIN"
    for process in $RSDEV_PROCESSES; do
      pid="$(job_pid "$(_label "$app" "$process")")"
      [ -n "$pid" ] || continue
      pids="$pids $pid"
      case "$process" in
        server)
          # nodemon stays alive when a build fails, so ask the port, not the process.
          if nc -z 127.0.0.1 "$(state_get "$app" SERVER_PORT)" >/dev/null 2>&1; then
            printf '  %-8s running, port %s\n' "$process" "$(state_get "$app" SERVER_PORT)"
          else printf '  %-8s not answering: still building, or the build failed. See: rsdev logs %s server\n' "$process" "$app"; fi ;;
        vite)   printf '  %-8s running, port %s\n' "$process" "$(state_get "$app" VITE_PORT)" ;;
        *)      printf '  %-8s running\n' "$process" ;;
      esac
    done
    if [ -z "$pids" ]; then echo "  stopped"
    else
      kb="$(ps -o rss= -p "$(_process_tree "$pids" | awk '{printf "%s%s", s, $1; s = ","}')" | awk '{t += $1} END {print t + 0}')"
      printf '  %-8s %s MB\n' memory $((kb / 1024))
    fi
    size="$(du -sh "$(app_dir "$app")/target" 2>/dev/null | cut -f1 | tr -d ' ')" || size=''
    [ -z "$size" ] || printf '  %-8s %s of build files\n' disk "$size"
  done
  [ "$any" = yes ] || echo "No apps yet. Create one with: rsdev new <app>"
  echo
  printf '%-10s %s\n' nginx "$(_state_word daemon_loaded dev.rs.nginx)"
  printf '%-10s %s\n' DNS "$(_state_word job_loaded dev.rs.dnsmasq)"
  if containers="$(docker ps --filter label=com.docker.compose.project=rsdev --format '{{.Label "com.docker.compose.service"}}' 2>/dev/null)"; then
    for service in $RSDEV_SERVICES; do
      printf '%-10s %s\n' "$service" "$(_state_word grep -qx "$service" <<< "$containers")"
    done
  else echo "Docker isn't running"; fi
}
