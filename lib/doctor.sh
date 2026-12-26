#!/bin/bash
# Report what is missing or broken, with the fix. Changes nothing and never uses sudo.
_missing=0
_check() { # <description> <fix> <command...>
  local description="$1" fix="$2"; shift 2
  if "$@" >/dev/null 2>&1; then ok "$description"
  else err "$description"; printf '       fix: %s\n' "$fix" >&2; _missing=$((_missing + 1)); fi
}

_is_apple_silicon() { [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ]; }
_has_mkcert_root() { [ -f "$(mkcert -CAROOT)/rootCA.pem" ]; }
_check_port() { # <port> <what for> <command that says whether rs.dev holds it>
  local owner; owner="$(port_owner "$1")"
  if [ -z "$owner" ] || "$3" "$1" >/dev/null 2>&1; then ok "port $1 ($2)"; return 0; fi
  err "port $1 is used by $owner, but rs.dev needs it for $2"
  printf '       fix: stop that program, or see: lsof -nP -iTCP:%s\n' "$1" >&2
  _missing=$((_missing + 1))
}
_dns_is_ours() { job_loaded dev.rs.dnsmasq; }
_container_is_ours() { [ -n "$(docker ps -q --filter label=com.docker.compose.project=rsdev --filter "publish=$1" 2>/dev/null)" ]; }

doctor_required() {
  _missing=0
  _check "macOS on Apple Silicon" "rs.dev only supports Apple Silicon Macs" _is_apple_silicon
  _check "nginx" "brew install nginx" command -v nginx
  _check "dnsmasq" "brew install dnsmasq" command -v dnsmasq
  _check "mkcert" "brew install mkcert" command -v mkcert
  _check "mkcert's certificate authority" "mkcert -install" _has_mkcert_root
  _check "Docker is running" "start OrbStack or Docker Desktop" docker info
  _check "Docker Compose" "update OrbStack or Docker Desktop" docker compose version
  _check "nvm" "install nvm: https://github.com/nvm-sh/nvm" test -f "$NVM_DIR/nvm.sh"
  _check "Node 22.18+, 24.11+ or 26+" "nvm install 24" node_any_suitable
  _check_port "$RSDEV_DNS_PORT" "DNS" _dns_is_ours
  _check_port "$RSDEV_POSTGRES_PORT" "Postgres" _container_is_ours
  _check_port "$RSDEV_REDIS_PORT" "Redis" _container_is_ours
  [ "$_missing" = 0 ]
}

is_set_up() { [ -e "$RSDEV_RESOLVER" ] || [ -e "$RSDEV_LAUNCHDAEMONS/dev.rs.nginx.plist" ]; }

doctor_installed() {
  _missing=0
  _check "address $RSDEV_ADDRESS" "rsdev setup" address_exists
  _check "resolver file $RSDEV_RESOLVER" "rsdev setup" test -f "$RSDEV_RESOLVER"
  _check "DNS server" "rsdev setup" job_loaded dev.rs.dnsmasq
  _check "nginx server" "rsdev setup" daemon_loaded dev.rs.nginx
  _check "Rust $RUST_VERSION" "rsdev setup" rust_installed
  _check "Laravel CLI $LARAVEL_CLI_VERSION" "rsdev setup" laravel_cli_installed
  [ "$_missing" = 0 ]
}

cmd_doctor() {
  local failed=0
  log "requirements"
  doctor_required || failed=1
  log "rs.dev"
  if is_set_up; then doctor_installed || failed=1; else step "not set up yet: rsdev setup"; fi
  return "$failed"
}
