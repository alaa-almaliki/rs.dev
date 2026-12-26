#!/bin/bash
# Set up and remove apps.

# Services an app needs from rs.dev, one per line.
app_services() { # <app>
  local on
  [ -n "$(state_get "$1" INDEX)" ] || return 0 # not set up by rs.dev
  if [ "$(state_get "$1" DB_MANAGED)" = 1 ]; then
    on="$(manifest_get "$1" postgres)" || return 1
    [ "$on" = false ] || echo postgres
  fi
  on="$(manifest_get "$1" redis)" || return 1
  [ "$on" = false ] || echo redis
}

_app_services_up() {
  local service
  for service in $(app_services "$1"); do service_up "$service" || return 1; done
}
app_services_up() { with_lock services _app_services_up "$1"; }

require_setup() { is_set_up || die "rs.dev isn't set up yet. Run: rsdev setup"; }
# Tests use copies of an app's database called <app>_1, <app>_2 and so on.
refuse_test_name() { # <app>
  local end="${1##*-}"
  if [ -f "$RSDEV_STATE/$1" ] || [ "$end" = "$1" ]; then return 0; fi
  case "$end" in *[!0-9]*) return 0 ;; esac
  die "an app name can't end in -$end, because '${1%-*}' would use that name for its test databases. Try: ${1%-*}$end"
}
require_registered() { # <app>
  require_app_name "${1-}"
  [ "$(state_get "$1" REGISTERED)" = 1 ] || die "rs.dev doesn't know '$1'. Run: rsdev init $1"
}

_init_database() { # <app>
  service_up postgres && db_ensure "$1" && services_stop_unused
}

cmd_init() { # <app> [--use-postgres]
  init_app "$@"
  local app="$1" dir; dir="$(app_dir "$1")"
  if ! laravel_trusts_proxy "$dir"; then
    printf '\n%s would build http:// links, because it does not trust nginx yet.\nIn src/app.rs, add this line inside with_middleware:\n\n    %s\n\n' "$app" "$LARAVEL_TRUST_LINE"
  fi
  echo "Next:"
  if [ -z "$(dotenv_get "$dir/.env" APP_KEY)" ]; then echo "  rsdev laravel $app key:generate"; fi
  echo "  rsdev laravel $app migrate"
  echo "  rsdev up $app"
}

init_app() { # <app> [--use-postgres]
  local app="${1-}" use_postgres=no dir env old on
  require_app_name "$app"
  case "$#:${2-}" in 1:) ;; 2:--use-postgres) use_postgres=yes ;; *) die "usage: rsdev init <app> [--use-postgres]" ;; esac
  dir="$(app_dir "$app")"; env="$dir/.env"

  # Everything that can be wrong is checked before anything is created.
  require_setup
  refuse_test_name "$app"
  [ -d "$dir" ] || die "$dir does not exist. Put the app there, or create one with: rsdev new $app"
  laravel_is_app "$dir" || die "$dir is not a Laravel Rust app: its Cargo.toml has no laravel-rust dependency"
  [ -f "$env" ] || [ -f "$dir/.env.example" ] || die "$dir has no .env or .env.example"
  node_bin_dir "$app" >/dev/null || exit 1
  if [ -f "$(manifest_file "$app")" ]; then manifest_get "$app" framework >/dev/null || exit 1; fi

  state_allocate "$app"
  manifest_write_default "$app"
  if [ ! -e "$dir/rust-toolchain.toml" ] && [ ! -e "$dir/rust-toolchain" ]; then
    render "$RSDEV_TEMPLATES/manifest/rust-toolchain.toml.tmpl" "$dir/rust-toolchain.toml"
  fi
  skill_add "$app"
  if [ ! -f "$env" ]; then cp "$dir/.env.example" "$env"; step "made .env from .env.example"; fi

  on="$(manifest_get "$app" postgres)" || exit 1
  if [ "$on" = false ]; then
    state_set "$app" DB_MANAGED 0
  elif [ "$use_postgres" = yes ] || laravel_wants_our_database "$app"; then
    if ! laravel_wants_our_database "$app"; then
      old="$(dotenv_get "$env" DATABASE_URL | sed 's|//[^@/]*@|//|')"
      warn "switching from $old to a new, empty rs.dev database: no data was copied"
      case "$(dotenv_get "$env" DB_CONNECTION)" in ''|postgres) ;; *) warn "also set DB_CONNECTION=postgres in $env" ;; esac
    fi
    state_set "$app" DB_MANAGED 1
    with_lock services _init_database "$app" || die "the database for $app could not be made"
  else
    state_set "$app" DB_MANAGED 0
    step "$app keeps its own database settings. To give it an rs.dev database: rsdev init $app --use-postgres"
  fi

  laravel_configure_env "$app" || die "could not update $env"
  cert_issue "$app"
  vhost_add "$app" || die "$app has no web address yet. Fix the problem above, then run: rsdev init $app"
  state_set "$app" REGISTERED 1
  ok "$app is set up at https://$app.$RSDEV_DOMAIN"
}

cmd_new() { # <app>
  local app="${1-}" dir
  require_app_name "$app"
  [ $# -eq 1 ] || die "usage: rsdev new <app>"
  dir="$(app_dir "$app")"
  require_setup
  refuse_test_name "$app"
  if [ -e "$dir" ]; then die "$dir already exists. To use it: rsdev init $app, then rsdev up $app"; fi
  if [ -f "$RSDEV_STATE/$app" ]; then
    warn "an earlier app named $app left its database, and this one will use it. For an empty one, run this afterwards: rsdev db $app reset"
  fi

  mkdir -p "$RSDEV_PROJECTS"
  log "creating $dir. The first build takes about a minute"
  ( laravel_create "$app" ) || die "laravel new failed. What it made so far is in $dir: look through it and delete it before trying again"
  if [ ! -e "$dir/.git" ]; then git -C "$dir" init -q || warn "could not make a git repository in $dir"; fi
  laravel_add_trust_proxy "$dir/src/app.rs" || warn "could not change $dir/src/app.rs"
  init_app "$app"
  laravel_migrate "$app" || die "$app is set up, but its migrations failed. Fix the problem above, then run: rsdev laravel $app migrate && rsdev up $app"
  cmd_up "$app"
}

# The skill tells coding agents how to use rsdev. Each app gets a copy, to commit with its code.
RSDEV_SKILL="$RSDEV_ROOT/ai/skills/rsdev"
RSDEV_SKILL_DIRS=".claude/skills/rsdev .agents/skills/rsdev" # Claude Code, then other agents

skill_add() { # <app> [replace]; an existing copy stays unless replacing
  local place dest
  for place in $RSDEV_SKILL_DIRS; do
    dest="$(app_dir "$1")/$place"
    if [ -e "$dest" ] && [ "${2-}" != replace ]; then continue; fi
    if ! mkdir -p "$dest" || ! cp -R "$RSDEV_SKILL/." "$dest/"; then die "could not write $dest"; fi
  done
}

cmd_skill() { # [app]
  [ $# -le 1 ] || die "usage: rsdev skill [app]"
  local app apps
  if [ $# -eq 1 ]; then require_registered "$1"; apps="$1"; else apps="$(state_apps)"; fi
  [ -n "$apps" ] || die "no apps yet. Create one with: rsdev new <app>"
  for app in $apps; do
    if [ ! -d "$(app_dir "$app")" ]; then warn "skipped $app: $(app_dir "$app") does not exist"; continue; fi
    skill_add "$app" replace
    ok "$app has the current rsdev skill"
  done
}

cmd_clean() { # <app>
  [ $# -le 1 ] || die "usage: rsdev clean <app>"
  require_app_name "${1-}"
  [ -d "$(app_dir "$1")" ] || die "$(app_dir "$1") does not exist"
  require_stopped "$1"
  ( app_env_exec "$1" cargo clean ) || exit 1
  ok "$1's build files are deleted. The next start builds everything again"
}

cmd_remove() { # <app> [--purge]
  local app="${1-}" purge=no
  require_app_name "$app"
  case "$#:${2-}" in 1:) ;; 2:--purge) purge=yes ;; *) die "usage: rsdev remove <app> [--purge]" ;; esac
  [ -n "$(state_get "$app" INDEX)" ] || die "rs.dev doesn't know '$app'"
  if [ "$purge" = yes ]; then
    docker info >/dev/null 2>&1 || die "Docker isn't running, and deleting $app's database needs it. Nothing was changed"
    confirm "Delete $app's database, ports and password? Its code in $(app_dir "$app") stays." || exit 1
  fi

  app_stop "$app"
  vhost_remove "$app" || warn "nginx could not reload, so https://$app.$RSDEV_DOMAIN answers until it does. See: rsdev doctor"
  rm -f "${RSDEV_CERTS:?}/${app:?}.pem" "${RSDEV_CERTS:?}/${app:?}.key.pem"
  state_set "$app" REGISTERED 0
  if [ "$purge" = no ]; then
    with_lock services services_stop_unused || warn "a shared service could not be stopped"
    ok "$app is removed. Its code and database are kept. To bring it back: rsdev init $app"
    return 0
  fi
  if docker volume inspect rsdev_redis >/dev/null 2>&1; then # the next app may get the same numbers
    with_services redis redis_clear "$app" || die "$app is removed, but its data in Redis is not deleted. To try again: rsdev remove $app --purge"
  fi
  with_services postgres db_drop "$app" || die "$app is removed, but its database is not deleted. To try again: rsdev remove $app --purge"
  rm -f "${RSDEV_STATE:?}/${app:?}"
  rm -rf "${RSDEV_LOG:?}/${app:?}"
  ok "$app and its database are deleted. Its code is still in $(app_dir "$app"), and any backups in $RSDEV_BACKUPS"
}
