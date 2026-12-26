#!/bin/bash
# Install or remove everything rs.dev puts outside its own folder.
cmd_setup() {
  [ $# -eq 0 ] || die "usage: rsdev setup"
  doctor_required || die "fix the problems above, then run rsdev setup again"
  mkdir -p "$RSDEV_ETC"/{dnsmasq,nginx/sites} "$RSDEV_LOG" "$RSDEV_RUN" "$RSDEV_VAR"/{apps,launchd,tmp} "$RSDEV_PROJECTS"
  loopback_install
  dns_install
  cert_default
  nginx_install || die "setup stopped because nginx could not start"
  toolchain_install || die "the network is set up, but the tools are not. Run rsdev setup again"
  ok "rs.dev is set up"
  case ":$PATH:" in
    *":$RSDEV_ROOT/bin:"*) ;;
    *) printf '\nTo run rsdev from any folder, add this line to ~/.zshrc:\n\n  export PATH="%s/bin:$PATH"\n\n' "$RSDEV_ROOT" ;;
  esac
}

cmd_teardown() {
  local purge=no
  case "$#:${1-}" in 0:) ;; 1:--purge) purge=yes ;; *) die "usage: rsdev teardown [--purge]" ;; esac
  if [ "$purge" = yes ]; then
    docker info >/dev/null 2>&1 || die "start Docker first: the databases can't be deleted without it"
    confirm "Delete every app's database, ports and password? Code in projects/ is kept." || die "nothing was removed"
  fi
  local app
  for app in $(state_apps); do app_stop "$app"; done
  services_remove "$purge" || die "Docker must be running to delete the databases. Nothing else was removed"
  if is_set_up || address_exists; then
    log "sudo: remove nginx, the resolver file and the address $RSDEV_ADDRESS"
  fi
  nginx_remove
  dns_remove
  loopback_remove
  if [ "$purge" = yes ]; then
    rm -rf "${RSDEV_VAR:?}/apps" "${RSDEV_ETC:?}/nginx" "${RSDEV_ETC:?}/dnsmasq" "${RSDEV_ETC:?}/docker"
    rm -f "${RSDEV_CERTS:?}"/*.pem
    ok "rs.dev is removed, with its app settings"
  else
    ok "rs.dev is removed. Databases, ports and passwords are kept for the next setup."
  fi
}
