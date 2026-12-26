#!/bin/bash
# launchd jobs. Agents and app jobs run as the user; daemons run as root and need sudo.
_gui="gui/$(id -u)"

# --- Jobs in the user's domain, from any plist path ---
job_loaded() { launchctl print "$_gui/$1" >/dev/null 2>&1; }
job_pid()    { launchctl print "$_gui/$1" 2>/dev/null | awk '/^\tpid = / {print $3; exit}' || true; }
job_unload() { launchctl bootout "$_gui/$1" >/dev/null 2>&1 || true; }
job_load() { # <label> <plist>; retries, because an unload can still be finishing
  wait_for 10 launchctl bootstrap "$_gui" "$2" || die "launchd would not load $1 from $2"
}

agent_install() { # <label> <plist>
  local dst="$RSDEV_LAUNCHAGENTS/$1.plist"
  if ! cmp -s "$2" "$dst"; then
    mkdir -p "$RSDEV_LAUNCHAGENTS"
    cp "$2" "$dst"
    job_unload "$1"
  fi
  job_loaded "$1" || job_load "$1" "$dst"
}
agent_remove() { # <label>
  job_unload "$1"
  rm -f "${RSDEV_LAUNCHAGENTS:?}/${1:?}.plist"
}

# --- Daemons ---
daemon_loaded() { launchctl print "system/$1" >/dev/null 2>&1; }
daemon_install() { # <label> <plist>
  local dst="$RSDEV_LAUNCHDAEMONS/$1.plist"
  if ! cmp -s "$2" "$dst"; then
    sudo install -o root -g wheel -m 644 "$2" "$dst"
    if daemon_loaded "$1"; then sudo launchctl bootout "system/$1" >/dev/null 2>&1 || true; fi
  fi
  daemon_loaded "$1" || wait_for 10 sudo launchctl bootstrap system "$dst" || die "launchd would not load $1"
}
daemon_remove() { # <label>
  if daemon_loaded "$1"; then sudo launchctl bootout "system/$1" >/dev/null 2>&1 || true; fi
  if [ -e "$RSDEV_LAUNCHDAEMONS/$1.plist" ]; then
    sudo rm -f "${RSDEV_LAUNCHDAEMONS:?}/${1:?}.plist"
  fi
}
