#!/bin/bash
# rs.dev's own nginx, on 127.0.0.2 ports 80 and 443.
RSDEV_NGINX_CONF="$RSDEV_ETC/nginx/nginx.conf"
RSDEV_SITES="$RSDEV_ETC/nginx/sites"

nginx_render() { # sets RENDER_CHANGED
  local USER GROUP=staff RUN="$RSDEV_RUN" LOG_DIR="$RSDEV_LOG" SITES="$RSDEV_SITES" BREW_PREFIX
  local CERT="$RSDEV_CERTS/_default.pem" CERT_KEY="$RSDEV_CERTS/_default.key.pem"
  local ADDRESS="$RSDEV_ADDRESS" HTTP_PORT="$RSDEV_HTTP_PORT" HTTPS_PORT="$RSDEV_HTTPS_PORT"
  USER="$(id -un)"
  BREW_PREFIX="${HOMEBREW_PREFIX:-/opt/homebrew}"
  mkdir -p "$RSDEV_SITES" "$RSDEV_RUN" "$RSDEV_LOG"
  # Created here so they belong to the user, not to nginx's root process.
  touch "$RSDEV_LOG"/{nginx,nginx-error,nginx-access}.log
  render "$RSDEV_TEMPLATES/nginx/nginx.conf.tmpl" "$RSDEV_NGINX_CONF"
}

nginx_test() {
  local out
  out="$(sudo "$(command -v nginx)" -t -c "$RSDEV_NGINX_CONF" 2>&1)" || { err "nginx rejected its config: $out"; return 1; }
}
nginx_reload() {
  log "sudo: check nginx's config and reload it"
  nginx_test || return 1
  sudo "$(command -v nginx)" -c "$RSDEV_NGINX_CONF" -s reload
}

nginx_install() {
  local LABEL=dev.rs.nginx LOG="$RSDEV_LOG/nginx.log" NGINX_CONF="$RSDEV_NGINX_CONF" NGINX_BIN changed
  NGINX_BIN="$(command -v nginx)"
  nginx_render; changed="$RENDER_CHANGED"
  render "$RSDEV_TEMPLATES/launchd/nginx.plist.tmpl" "$RSDEV_PLISTS/$LABEL.plist"
  if daemon_loaded "$LABEL" && cmp -s "$RSDEV_PLISTS/$LABEL.plist" "$RSDEV_LAUNCHDAEMONS/$LABEL.plist"; then
    [ "$changed" = no ] || nginx_reload || return 1
    return 0
  fi
  log "sudo: check and start nginx on $RSDEV_ADDRESS, ports 80 and 443"
  nginx_test || return 1
  daemon_install "$LABEL" "$RSDEV_PLISTS/$LABEL.plist"
}
nginx_remove() { daemon_remove dev.rs.nginx; }

# If nginx isn't running, it reads the new file when it next starts.
_vhost_apply() { if daemon_loaded dev.rs.nginx; then nginx_reload; fi; }

vhost_add() { # <app>; its certificate must exist
  local APP="$1" HOST="$1.$RSDEV_DOMAIN" ADDRESS="$RSDEV_ADDRESS" HTTP_PORT="$RSDEV_HTTP_PORT" HTTPS_PORT="$RSDEV_HTTPS_PORT"
  local CERT="$RSDEV_CERTS/$1.pem" CERT_KEY="$RSDEV_CERTS/$1.key.pem" PAGES="$RSDEV_ETC/nginx/pages/$1" SERVER_PORT CERT_HASH
  local conf="$RSDEV_SITES/$1.conf" old=''
  SERVER_PORT="$(state_get "$1" SERVER_PORT)"
  CERT_HASH="$(shasum -a 256 < "$CERT" | cut -c1-16)" # so a renewed certificate causes a reload
  mkdir -p "$RSDEV_SITES" "$PAGES"
  render "$RSDEV_TEMPLATES/nginx/rebuilding.html.tmpl" "$PAGES/rebuilding.html"
  render "$RSDEV_TEMPLATES/nginx/rebuilding.txt.tmpl" "$PAGES/rebuilding.txt"
  if [ -f "$conf" ]; then old="$(cat "$conf")"; fi
  render "$RSDEV_TEMPLATES/nginx/vhost.conf.tmpl" "$conf"
  [ "$RENDER_CHANGED" = yes ] || return 0
  _vhost_apply && return 0
  if [ -n "$old" ]; then printf '%s\n' "$old" > "$conf"; else rm -f "${RSDEV_SITES:?}/${APP:?}.conf"; fi
  err "the web address for $1 was not changed"
  return 1
}

vhost_remove() { # <app>
  [ -e "$RSDEV_SITES/$1.conf" ] || return 0
  rm -f "${RSDEV_SITES:?}/${1:?}.conf"
  rm -rf "${RSDEV_ETC:?}/nginx/pages/${1:?}"
  _vhost_apply
}
