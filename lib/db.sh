#!/bin/bash
# App databases: one database and one role per app, in the shared Postgres.
_psql_admin() { # SQL on stdin
  _compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U postgres
}

db_url() { # <app>
  local name; name="$(app_ident "$1")"
  printf 'postgres://%s:%s@127.0.0.1:%s/%s' "$name" "$(state_get "$1" DB_PASSWORD)" "$RSDEV_POSTGRES_PORT" "$name"
}

# The app's tests make numbered copies of its database, connecting to "postgres" to do so.
db_ensure() { # <app>; the password goes through stdin, never a command line
  local name out; name="$(app_ident "$1")"
  out="$(_psql_admin 2>&1 <<SQL
SELECT 'CREATE ROLE $name' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$name') \gexec
ALTER ROLE $name LOGIN CREATEDB PASSWORD '$(state_get "$1" DB_PASSWORD)';
SELECT 'CREATE DATABASE $name OWNER $name' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = '$name') \gexec
REVOKE CONNECT ON DATABASE $name FROM PUBLIC;
REVOKE CONNECT ON DATABASE postgres FROM PUBLIC;
GRANT CONNECT ON DATABASE postgres TO $name;
SQL
  )" || { err "could not create the database $name: $out"; return 1; }
}

RSDEV_BACKUPS="$RSDEV_VAR/backups"
# Names used while swapping. Apps' own databases all start with app_, so these can't be one.
_db_new_name() { printf 'restore_%s' "$(app_ident "$1")"; }
_db_old_name() { printf 'replaced_%s' "$(app_ident "$1")"; }

db_drop() { # <app>: its database, the copies its tests made, and its role
  local name out; name="$(app_ident "$1")"
  out="$(_psql_admin 2>&1 <<SQL
DROP DATABASE IF EXISTS $name WITH (FORCE);
DROP DATABASE IF EXISTS $(_db_new_name "$1") WITH (FORCE);
DROP DATABASE IF EXISTS $(_db_old_name "$1") WITH (FORCE);
SELECT format('DROP DATABASE %I WITH (FORCE)', datname) FROM pg_database WHERE datdba = (SELECT oid FROM pg_roles WHERE rolname = '$name') \gexec
SELECT 'DROP OWNED BY $name' WHERE EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$name') \gexec
DROP ROLE IF EXISTS $name;
SQL
  )" || { err "could not delete the database $name: $out"; return 1; }
}

_db_shell() {
  local name tty=(); name="$(app_ident "$1")"
  [ -t 0 ] || tty=(-T)
  _compose exec ${tty[@]+"${tty[@]}"} postgres psql -U "$name" -d "$name"
}

_db_dump() { # <app> <file>
  tmp="$(mktemp "$2.XXXXXX")" || return 1 # mktemp makes it mode 600
  trap 'rm -f "${tmp:?}"' EXIT # not local, so it still exists here; this runs in a subshell
  _compose exec -T postgres pg_dump --no-owner --no-acl -U postgres "$(app_ident "$1")" | gzip > "$tmp" \
    || { err "the dump failed, so no file was written"; return 1; }
  # A link fails if the file has appeared since, where mv would overwrite it.
  ln "$tmp" "$2" || return 1
  ok "saved $1's database to $2"
}

# Told apart by the first bytes, so a damaged .gz fails instead of being read as SQL.
_db_read() { if [ "$(head -c 2 "$1" | xxd -p)" = 1f8b ]; then gunzip -c < "$1"; else cat "$1"; fi; }

# Load into a new database first. The current one is only replaced once that has worked.
_db_restore() { # <app> <file>
  local name new old out; name="$(app_ident "$1")"; new="$(_db_new_name "$1")"; old="$(_db_old_name "$1")"
  out="$(_psql_admin 2>&1 <<SQL
DROP DATABASE IF EXISTS $new WITH (FORCE);
CREATE DATABASE $new OWNER $name;
REVOKE CONNECT ON DATABASE $new FROM PUBLIC;
SQL
  )" || { err "could not make a database to restore into: $out"; return 1; }
  if ! out="$(_db_read "$2" | _compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U "$name" -d "$new" 2>&1 >/dev/null)"; then
    err "$2 could not be loaded: $out"
    err "$1's current database is unchanged"
    _psql_admin >/dev/null 2>&1 <<< "DROP DATABASE IF EXISTS $new WITH (FORCE);" || true
    return 1
  fi
  out="$(_psql_admin 2>&1 <<SQL
DROP DATABASE IF EXISTS $old WITH (FORCE);
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('$name', '$new') \g /dev/null
BEGIN;
ALTER DATABASE $name RENAME TO $old;
ALTER DATABASE $new RENAME TO $name;
COMMIT;
DROP DATABASE $old WITH (FORCE);
SQL
  )" || { err "could not finish replacing $1's database: $out"; return 1; }
  ok "restored $1's database from $2"
}

_db_reset() { # <app>
  local name out; name="$(app_ident "$1")"
  out="$(_psql_admin 2>&1 <<< "DROP DATABASE IF EXISTS $name WITH (FORCE);")" || { err "could not delete $name: $out"; return 1; }
  db_ensure "$1"
}

require_stopped() { # <app>
  local rc=0
  app_running "$1" || rc=$?
  case "$rc" in 1) ;; 0) die "$1 is running. Stop it first: rsdev down $1" ;; *) die "could not tell whether $1 is running, so nothing was changed" ;; esac
}

cmd_db() { # <app> [shell|dump [file]|restore <file>|reset]
  local app="${1-}" action="${2:-shell}" file="${3-}"
  require_registered "$app"
  case "$action:$#" in
    shell:[12]|dump:[23]|restore:3|reset:2) ;;
    *) die "usage: rsdev db <app> [shell | dump [file] | restore <file> | reset]" ;;
  esac
  laravel_notice_database "$app"
  [ "$(state_get "$app" DB_MANAGED)" = 1 ] \
    || die "$app uses its own database (see DATABASE_URL in its .env), which rs.dev doesn't touch"
  case "$action" in
    shell) with_services postgres _db_shell "$app" ;;
    dump)
      if [ -z "$file" ]; then
        mkdir -p "$RSDEV_BACKUPS"; file="$RSDEV_BACKUPS/$app-$(date +%Y%m%d-%H%M%S).sql.gz"
      fi
      [ -d "$(dirname "$file")" ] || die "the folder $(dirname "$file") does not exist"
      [ ! -e "$file" ] || die "$file already exists"
      with_services postgres _db_dump "$app" "$file" ;;
    restore)
      [ -f "$file" ] && [ -r "$file" ] || die "cannot read $file"
      require_stopped "$app"
      confirm "Replace everything in $app's database with $file?" || exit 1
      with_services postgres _db_restore "$app" "$file" ;;
    reset)
      require_stopped "$app"
      confirm "Delete everything in $app's database and migrate it again?" || exit 1
      with_services postgres _db_reset "$app" || exit 1
      laravel_migrate "$app" || die "$app's database is empty, but the migrations failed. Fix the problem above, then run: rsdev laravel $app migrate"
      ok "$app's database is new and migrated" ;;
  esac
}
