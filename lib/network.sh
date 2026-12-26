#!/bin/bash
# The 127.0.0.2 address, DNS for rs.test, and certificates.
RSDEV_RESOLVER="$RSDEV_RESOLVER_DIR/$RSDEV_DOMAIN"
RSDEV_PLISTS="$RSDEV_VAR/launchd"

address_exists() { [[ "$(ifconfig lo0)" == *"inet $RSDEV_ADDRESS "* ]]; }

loopback_install() {
  local LABEL=dev.rs.loopback
  render "$RSDEV_TEMPLATES/launchd/loopback.plist.tmpl" "$RSDEV_PLISTS/$LABEL.plist"
  if address_exists && daemon_loaded "$LABEL" && cmp -s "$RSDEV_PLISTS/$LABEL.plist" "$RSDEV_LAUNCHDAEMONS/$LABEL.plist"; then return 0; fi
  log "sudo: add the address $RSDEV_ADDRESS, now and at every startup"
  # Loaded but the address is gone: load it again, since it only runs once.
  if daemon_loaded "$LABEL"; then sudo launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true; fi
  daemon_install "$LABEL" "$RSDEV_PLISTS/$LABEL.plist"
  wait_for 10 address_exists || die "$RSDEV_ADDRESS did not appear"
}
loopback_remove() {
  if address_exists; then sudo ifconfig lo0 -alias "$RSDEV_ADDRESS"; fi
  daemon_remove dev.rs.loopback
}

resolver_text() { printf 'nameserver 127.0.0.1\nport %s\n' "$RSDEV_DNS_PORT"; }

dns_install() {
  local LABEL=dev.rs.dnsmasq LOG="$RSDEV_LOG/dnsmasq.log" DNS_PORT="$RSDEV_DNS_PORT"
  local DNSMASQ_BIN DNSMASQ_CONF="$RSDEV_ETC/dnsmasq/rsdev.conf"
  DNSMASQ_BIN="$(command -v dnsmasq)"
  render "$RSDEV_TEMPLATES/dnsmasq/rsdev.conf.tmpl" "$DNSMASQ_CONF"
  [ "$RENDER_CHANGED" = no ] || job_unload "$LABEL"
  render "$RSDEV_TEMPLATES/launchd/dnsmasq.plist.tmpl" "$RSDEV_PLISTS/$LABEL.plist"
  agent_install "$LABEL" "$RSDEV_PLISTS/$LABEL.plist"
  if resolver_text | cmp -s - "$RSDEV_RESOLVER"; then return 0; fi
  log "sudo: write $RSDEV_RESOLVER, so macOS asks rs.dev about $RSDEV_DOMAIN names"
  sudo mkdir -p "$RSDEV_RESOLVER_DIR"
  resolver_text | sudo tee "$RSDEV_RESOLVER" >/dev/null
}
dns_remove() {
  if [ -e "$RSDEV_RESOLVER" ]; then
    sudo rm -f "${RSDEV_RESOLVER_DIR:?}/${RSDEV_DOMAIN:?}"
  fi
  agent_remove dev.rs.dnsmasq
}

# Named <app>.key.pem: with <app>-key.pem, an app called demo-key would share demo's file.
_cert_make() ( # <file name> <host...>; keeps a certificate with 30 days left
  cert="$RSDEV_CERTS/$1.pem" key="$RSDEV_CERTS/$1.key.pem"; shift
  if [ -f "$key" ] && openssl x509 -in "$cert" -noout -checkend 2592000 >/dev/null 2>&1; then exit 0; fi
  umask 077
  mkdir -p "$RSDEV_CERTS"
  out="$(mkcert -cert-file "$cert" -key-file "$key" "$@" 2>&1)" || die "mkcert could not issue a certificate: $out"
  chmod 600 "$key"
)
cert_default() { _cert_make _default "$RSDEV_DOMAIN"; }
cert_issue()   { _cert_make "$1" "$1.$RSDEV_DOMAIN" "*.$1.$RSDEV_DOMAIN"; }
