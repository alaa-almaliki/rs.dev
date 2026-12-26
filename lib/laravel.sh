#!/bin/bash
# Everything specific to Laravel Rust, so a new release means changes in one file.
LARAVEL_CLI_VERSION=0.5.5
LARAVEL_CLI_URL="https://github.com/laravel/cli-releases/releases/download/v$LARAVEL_CLI_VERSION/laravel-cli-aarch64-apple-darwin.tar.xz"
LARAVEL_CLI_SHA256=684a6b83950a8806856b842f44c868ce6c011918049f7c037e2a87289659488a

laravel_cli_installed() { [ "$("$RSDEV_TOOLCHAIN/bin/laravel" --version 2>/dev/null)" = "Laravel CLI $LARAVEL_CLI_VERSION" ]; }
laravel_cli_install() (
  if laravel_cli_installed; then exit 0; fi
  log "installing the Laravel CLI $LARAVEL_CLI_VERSION into $RSDEV_TOOLCHAIN/bin"
  tmp="$(_download_dir)" || exit 1
  trap 'rm -rf "${tmp:?}"' EXIT
  curl --proto '=https' --tlsv1.2 -fsSL -o "$tmp/cli.tar.xz" "$LARAVEL_CLI_URL" || die "could not download the Laravel CLI"
  [ "$(shasum -a 256 < "$tmp/cli.tar.xz" | cut -d' ' -f1)" = "$LARAVEL_CLI_SHA256" ] \
    || die "the Laravel CLI download does not match its expected checksum, so it was not installed"
  mkdir "$tmp/files"
  tar -xJf "$tmp/cli.tar.xz" -C "$tmp/files" || die "could not unpack the Laravel CLI"
  found="$(find "$tmp/files" -type f -name laravel | head -1)"
  [ -n "$found" ] || die "the Laravel CLI download has no laravel program in it"
  mkdir -p "$RSDEV_TOOLCHAIN/bin"
  install -m 755 "$found" "$RSDEV_TOOLCHAIN/bin/laravel"
  laravel_cli_installed || die "the Laravel CLI was installed but does not run"
)

LARAVEL_DEFAULT_DATABASE_URL=postgres://postgres@127.0.0.1/laravel
LARAVEL_TRUST_LINE='middleware.trust_proxies(["127.0.0.1"]);'

laravel_is_app() { # <dir>
  [ -f "$1/Cargo.toml" ] && grep -Eq '^[^#]*laravel-rust' "$1/Cargo.toml"
}

laravel_create() { # <app>: make projects/<app>; no git, no settings
  cd "$RSDEV_PROJECTS" || return 1
  local node; node="$(node_bin_dir "$1")" || return 1
  # The CLI notes the latest version in ~/.laravel, and offers to install it outside
  # rs.dev. A home folder of its own keeps that away; npm still uses the owner's.
  export npm_config_userconfig="${npm_config_userconfig:-$HOME/.npmrc}" npm_config_cache="${npm_config_cache:-$HOME/.npm}"
  export HOME="$RSDEV_TOOLCHAIN/home" LARAVEL_CLI_UPDATE_ATTEMPTED=1
  mkdir -p "$HOME"
  CARGO_HOME="$RSDEV_TOOLCHAIN/cargo" RUSTUP_HOME="$RSDEV_TOOLCHAIN/rustup" \
    PATH="$RSDEV_TOOLCHAIN/bin:$RSDEV_TOOLCHAIN/cargo/bin:$node:$PATH" laravel new "$1" --rust </dev/null
}

# Make the app believe nginx when it says a request came over https. Only edits a
# file that looks exactly as generated; otherwise the owner adds the line.
laravel_add_trust_proxy() { # <src/app.rs>
  local anchor='        .with_middleware(|middleware, _| {' tmp
  if grep -Eqs '^[^/]*trust_proxies' "$1"; then return 0; fi
  if [ "$(grep -cxF -- "$anchor" "$1" 2>/dev/null)" != 1 ]; then
    warn "$1 is not as expected, so it was not changed. Without this line inside with_middleware, the app builds http:// links:"
    printf '\n    %s\n\n' "$LARAVEL_TRUST_LINE" >&2
    return 0
  fi
  tmp="$(mktemp "$1.XXXXXX")" || return 1
  ANCHOR="$anchor" LINE="            $LARAVEL_TRUST_LINE" awk '{print} $0 == ENVIRON["ANCHOR"] {print ENVIRON["LINE"]}' "$1" > "$tmp" &&
    cat "$tmp" > "$1" # keeps the file's own permissions
  rm -f "${tmp:?}"
}

laravel_migrate() { ( cmd_laravel "$1" migrate ); } # <app>

laravel_trusts_proxy() { # <dir>
  grep -rEqs --include='*.rs' '^[^/]*trust_proxies' "$1/src"
}

# Whether the app's database is, or should become, one rs.dev provides.
laravel_wants_our_database() { # <app>
  local env url connection
  env="$(app_dir "$1")/.env"
  url="$(dotenv_get "$env" DATABASE_URL)"
  connection="$(dotenv_get "$env" DB_CONNECTION)"
  case "$url" in "postgres://$(app_ident "$1"):"*"@127.0.0.1:$RSDEV_POSTGRES_PORT/$(app_ident "$1")"|"postgres://$(app_ident "$1"):"*"@127.0.0.1:$RSDEV_POSTGRES_PORT/$(app_ident "$1")?"*) return 0 ;; esac
  case "$connection" in ''|postgres) ;; *) return 1 ;; esac
  [ -z "$url" ] || [ "$url" = "$LARAVEL_DEFAULT_DATABASE_URL" ]
}

# If the owner has pointed .env at another database since, that is what the app uses.
laravel_notice_database() { # <app>
  [ "$(state_get "$1" DB_MANAGED)" = 1 ] || return 0
  if laravel_wants_our_database "$1"; then return 0; fi
  state_set "$1" DB_MANAGED 0
  warn "$1 now uses the database in its .env, $(dotenv_get "$(app_dir "$1")/.env" DATABASE_URL | sed 's|//[^@/]*@|//|'). Its rs.dev database is kept. To go back to it: rsdev init $1 --use-postgres"
}

laravel_configure_env() { # <app>: set rs.dev's keys, and no others
  local env redis databases=''; env="$(app_dir "$1")/.env"
  redis="$(manifest_get "$1" redis)" || return 1
  if [ "$redis" = true ]; then databases="$(redis_databases "$1")" || return 1; fi
  dotenv_set "$env" APP_URL "https://$1.$RSDEV_DOMAIN" &&
  dotenv_set "$env" SERVER_HOST 127.0.0.1 &&
  dotenv_set "$env" SERVER_PORT "$(state_get "$1" SERVER_PORT)" &&
  dotenv_set "$env" REVERB_SERVER_HOST 127.0.0.1 || return 1
  if [ "$(state_get "$1" DB_MANAGED)" = 1 ]; then
    case "$(dotenv_get "$env" DATABASE_URL)" in
      "$(db_url "$1")?"*) ;; # ours, with options the owner added
      *) dotenv_set "$env" DATABASE_URL "$(db_url "$1")" || return 1 ;;
    esac
  fi
  if [ -n "$databases" ]; then
    dotenv_set "$env" REDIS_URL "redis://127.0.0.1:$RSDEV_REDIS_PORT" &&
    dotenv_set "$env" REDIS_DB "${databases% *}" &&
    dotenv_set "$env" REDIS_CACHE_DB "${databases#* }"
  fi
}

laravel_process_exec() { # <app> <server|queue|vite>
  local app="$1" process="$2"
  case "$process" in
    server|queue) app_env_exec "$app" npm run "dev:$process" ;;
    vite)
      # Vite serves HTTPS itself, at the app's own hostname.
      export VITE_DEV_SERVER_KEY="$RSDEV_CERTS/$app.key.pem" VITE_DEV_SERVER_CERT="$RSDEV_CERTS/$app.pem"
      app_env_exec "$app" npm run dev:vite -- --host "$app.$RSDEV_DOMAIN" --port "$(state_get "$app" VITE_PORT)" --strictPort ;;
    *) die "unknown process: $process" ;;
  esac
}

# Vite writes this file, and leaves it behind if it is killed. The app would then
# send browsers to a server that isn't there.
laravel_forget_vite() { rm -f "${RSDEV_PROJECTS:?}/${1:?}/public/hot"; }
