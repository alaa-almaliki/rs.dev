#!/bin/bash
# Rust, the Laravel CLI and Node.
: "${NVM_DIR:=$HOME/.nvm}"

# Laravel Rust needs ^22.18.0 || ^24.11.0 || >=26.0.0
node_version_ok() { # <v1.2.3>
  [[ "$1" =~ ^v([0-9]+)\.([0-9]+)\.[0-9]+$ ]] || return 1
  local major="${BASH_REMATCH[1]}" minor="${BASH_REMATCH[2]}"
  case "$major" in
    22) [ "$minor" -ge 18 ] ;;
    24) [ "$minor" -ge 11 ] ;;
    *)  [ "$major" -ge 26 ] ;;
  esac
}

node_any_suitable() {
  local dir
  for dir in "$NVM_DIR"/versions/node/*; do
    if [ -d "$dir" ] && node_version_ok "$(basename "$dir")"; then return 0; fi
  done
  return 1
}

RUST_VERSION=1.100.1
RUST_BIN="$RSDEV_TOOLCHAIN/rustup/toolchains/$RUST_VERSION-aarch64-apple-darwin/bin"

# The folder holding the Node an app should use: its .nvmrc, otherwise nvm's default.
node_bin_dir() { # <app>
  local want=default version file
  file="$(app_dir "$1")/.nvmrc"
  if [ -f "$file" ]; then want="$(tr -d '[:space:]' < "$file")"; fi
  # nvm breaks under strict mode, so it gets its own shell.
  version="$(NVM_DIR="$NVM_DIR" /bin/bash -c 'set +eu; . "$NVM_DIR/nvm.sh" --no-use; nvm version "$1"' _ "$want" 2>/dev/null)" || true
  if [ ! -d "$NVM_DIR/versions/node/$version/bin" ] || [ -z "$version" ]; then
    if [ "$want" = default ]; then die "nvm has no default Node. Run: nvm install 24"; fi
    die "$file asks for Node $want, which isn't installed. Run: nvm install $want"
  fi
  node_version_ok "$version" || die "$1 would run on Node $version, but Laravel Rust needs 22.18+, 24.11+ or 26+. Put a newer version in $file"
  printf '%s' "$NVM_DIR/versions/node/$version/bin"
}

app_env_load() { # <app>: go to the app and put its tools first
  local node
  [ -d "$(app_dir "$1")" ] || die "$(app_dir "$1") does not exist"
  node="$(node_bin_dir "$1")" || exit 1
  cd "$(app_dir "$1")" || exit 1
  export CARGO_HOME="$RSDEV_TOOLCHAIN/cargo" RUSTUP_HOME="$RSDEV_TOOLCHAIN/rustup"
  export PATH="$RSDEV_TOOLCHAIN/bin:$CARGO_HOME/bin:$node:$PATH"
}
app_env_exec() { # <app> <command...>
  app_env_load "$1"; shift
  exec "$@"
}

_pass_through() { # <program> <app> <args...>
  local program="$1" app="${2-}"
  require_app_name "$app"
  shift 2
  app_env_exec "$app" "$program" "$@"
}

# App commands such as migrate need the database, so it runs for as long as they do.
_with_app_services() { # <tool> <app> <args>
  local services
  require_app_name "${2-}"
  laravel_notice_database "$2"
  services="$(app_services "$2")" || exit 1
  if [ -z "$services" ]; then _pass_through "$@"; fi
  with_services "$services" _pass_through "$@"
}
cmd_laravel() { _with_app_services laravel "$@"; }
cmd_cargo() {
  case "${2-}" in
    test|t|nextest|run|r) _with_app_services cargo "$@" ;; # these run the app's code
    *) _pass_through cargo "$@" ;;
  esac
}
cmd_npm()     { _pass_through npm "$@"; }

cmd_env() { # <app>
  require_app_name "${1-}"
  [ -d "$(app_dir "$1")" ] || die "$(app_dir "$1") does not exist"
  local node; node="$(node_bin_dir "$1")" || exit 1
  cat <<ENV
# Paths for editors and other tools. To use them in this shell: eval "\$(rsdev env $1)"
export CARGO_HOME="$RSDEV_TOOLCHAIN/cargo"
export RUSTUP_HOME="$RSDEV_TOOLCHAIN/rustup"
export PATH="$RSDEV_TOOLCHAIN/bin:$RSDEV_TOOLCHAIN/cargo/bin:$node:\$PATH"
# cargo: $RSDEV_TOOLCHAIN/cargo/bin/cargo
# Rust toolchain: ${RUST_BIN%/bin}
ENV
}

cmd_shell() { # <app>
  require_app_name "${1-}"
  local rc="$RSDEV_VAR/shell"
  app_env_load "$1"
  # The user's own startup files run first; they may put other tools ahead of ours.
  export RSDEV_SHELL_PATH="$PATH"
  mkdir -p "$rc"
  echo "Shell for $1. Leave it with: exit"
  case "$(basename "${SHELL:-/bin/zsh}")" in
    bash)
      printf '[ ! -f ~/.bashrc ] || . ~/.bashrc\nexport PATH="$RSDEV_SHELL_PATH"\n' > "$rc/bashrc"
      exec "$SHELL" --rcfile "$rc/bashrc" -i ;;
    *)
      printf '[ ! -f ~/.zshenv ] || . ~/.zshenv\n' > "$rc/.zshenv"
      printf 'ZDOTDIR="$HOME"\n[ ! -f ~/.zshrc ] || . ~/.zshrc\nexport PATH="$RSDEV_SHELL_PATH"\n' > "$rc/.zshrc"
      ZDOTDIR="$rc" exec /bin/zsh -i ;;
  esac
}

rust_installed() { [ "$("$RUST_BIN/rustc" --version 2>/dev/null | cut -d' ' -f2)" = "$RUST_VERSION" ]; }
rust_install() (
  if rust_installed; then exit 0; fi
  log "installing Rust $RUST_VERSION into $RSDEV_TOOLCHAIN (nothing outside it changes)"
  tmp="$(_download_dir)" || exit 1
  trap 'rm -rf "${tmp:?}"' EXIT
  curl --proto '=https' --tlsv1.2 -fsSL -o "$tmp/rustup.sh" https://sh.rustup.rs || die "could not download rustup"
  export CARGO_HOME="$RSDEV_TOOLCHAIN/cargo" RUSTUP_HOME="$RSDEV_TOOLCHAIN/rustup" RUSTUP_INIT_SKIP_PATH_CHECK=yes
  # The parts each app's rust-toolchain.toml asks for, so two processes never install them at once.
  sh "$tmp/rustup.sh" -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
    -c rustfmt -c clippy -c rust-src || die "Rust could not be installed"
  rust_installed || die "Rust was installed, but rustc $RUST_VERSION does not run"
)
_download_dir() { mkdir -p "$RSDEV_VAR/tmp"; mktemp -d "$RSDEV_VAR/tmp/download.XXXXXX"; }

toolchain_install() { rust_install && laravel_cli_install; }
