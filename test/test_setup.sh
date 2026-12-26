#!/bin/bash
. "$(dirname "$0")/lib.sh"
sandbox
rsdev_load common toolchain laravel launchd network nginx services db app process doctor setup

system_files() { find "$RSDEV_RESOLVER_DIR" "$RSDEV_LAUNCHDAEMONS" "$RSDEV_LAUNCHAGENTS" -type f | sort; }
contents() { find "$RSDEV_RESOLVER_DIR" "$RSDEV_LAUNCHDAEMONS" "$RSDEV_LAUNCHAGENTS" "$RSDEV_ETC" "$RSDEV_CERTS" -type f -exec shasum {} + | sort; }
calls() { cat "$STUB_LOG"; }

for v in v22.18.0 v22.21.1 v24.11.0 v26.0.0 v27.1.0; do assert_ok   "$v" node_version_ok "$v"; done
for v in v20.19.6 v22.17.1 v23.9.0 v24.10.0 v25.2.0 '' lts; do assert_fail "$v" node_version_ok "$v"; done

# Never set up
assert_ok   "teardown when never set up" rsdev teardown
assert_lacks "and it needs no sudo" "sudo " "$(calls)"
before="$(find "$SANDBOX" -type f ! -name calls.log | sort)"
assert_ok   "doctor passes" rsdev doctor
assert_eq   "doctor creates nothing" "$before" "$(find "$SANDBOX" -type f ! -name calls.log | sort)"
assert_lacks "doctor makes no sudo call" "sudo " "$(calls)"

# Missing requirements
touch "$STUB_STATE/docker-down"
assert_fail "doctor fails without Docker" rsdev doctor
assert_fail "setup fails without Docker" rsdev setup
assert_eq   "and installs nothing" "" "$(system_files)"
rm "$STUB_STATE/docker-down"
echo postgres > "$STUB_STATE/port.30000"
assert_contains "doctor names the program on a port" "30000 is used by postgres" "$(rsdev doctor 2>&1)"
assert_fail "a busy port fails" rsdev doctor
echo rsdev-postgres-1 > "$STUB_STATE/docker-ps"
assert_ok   "our own container may hold it" rsdev doctor
rm "$STUB_STATE/port.30000" "$STUB_STATE/docker-ps"
mv "$NVM_DIR/versions/node/v22.21.1" "$NVM_DIR/versions/node/v20.19.6"
assert_contains "doctor gives the Node fix" "nvm install 24" "$(rsdev doctor 2>&1)"
mv "$NVM_DIR/versions/node/v20.19.6" "$NVM_DIR/versions/node/v22.21.1"
rm "$STUB_STATE/ca/rootCA.pem"
assert_contains "doctor gives the mkcert fix" "mkcert -install" "$(rsdev doctor 2>&1)"
touch "$STUB_STATE/ca/rootCA.pem"

# Setup
out="$(rsdev setup 2>&1)"; rc=$?
assert_eq   "setup succeeds" 0 "$rc"
assert_contains "setup prints the PATH line" "export PATH=\"$RSDEV_ROOT/bin:\$PATH\"" "$out"
assert_eq   "only these system files" "$RSDEV_LAUNCHAGENTS/dev.rs.dnsmasq.plist
$RSDEV_LAUNCHDAEMONS/dev.rs.loopback.plist
$RSDEV_LAUNCHDAEMONS/dev.rs.nginx.plist
$RSDEV_RESOLVER_DIR/rs.test" "$(system_files | sort)"
assert_eq   "resolver file" "$(printf 'nameserver 127.0.0.1\nport 5356\n'; echo x)" "$(cat "$RSDEV_RESOLVER_DIR/rs.test"; echo x)"
assert_eq   "every listen line is on 127.0.0.2" "" "$(grep -E '^ *listen ' "$RSDEV_ETC/nginx/nginx.conf" | grep -vE '^ *listen 127\.0\.0\.2:')"
assert_ok   "there are listen lines" grep -qE '^ *listen 127\.0\.0\.2:443 ssl' "$RSDEV_ETC/nginx/nginx.conf"
assert_eq   "private key mode" 600 "$(stat -f %Lp "$RSDEV_CERTS/_default.key.pem")"
for f in $(system_files | grep plist); do assert_ok "$(basename "$f") is valid" plutil -lint "$f"; done
assert_ok   "doctor passes when set up" rsdev doctor
echo dnsmasq > "$STUB_STATE/port.5356"
assert_ok   "our own dnsmasq may hold 5356" rsdev doctor

# Again
first="$(contents)"; : > "$STUB_LOG"
assert_ok   "second setup" rsdev setup
assert_eq   "same files" "$first" "$(contents)"
assert_lacks "no sudo the second time" "sudo " "$(calls)"
rm "$STUB_STATE/job.dev.rs.nginx"
assert_fail "doctor notices a stopped nginx" rsdev doctor
assert_ok   "setup repairs it" rsdev setup
assert_ok   "nginx is loaded again" test -e "$STUB_STATE/job.dev.rs.nginx"
echo '# old' >> "$RSDEV_ETC/nginx/nginx.conf"; touch "$STUB_STATE/nginx-bad"; : > "$STUB_LOG"
assert_fail "a bad nginx config fails setup" rsdev setup
assert_lacks "and nginx is not reloaded" "-s reload" "$(calls)"
rm "$STUB_STATE/nginx-bad"

# Certificates
assert_ok   "cert_issue" cert_issue demo
assert_contains "app certificate names" "demo.rs.test *.demo.rs.test" "$(calls)"
assert_eq   "app key mode" 600 "$(stat -f %Lp "$RSDEV_CERTS/demo.key.pem")"
: > "$STUB_LOG"; cert_issue demo
assert_lacks "a valid certificate is kept" "cert-file" "$(calls)"

# Teardown
mkdir -p "$RSDEV_VAR/apps" "$RSDEV_PROJECTS/demo"; echo x > "$RSDEV_VAR/apps/demo"; : > "$STUB_LOG"
assert_fail "purge needs confirmation" rsdev teardown --purge
assert_eq   "refused purge removes nothing" 4 "$(system_files | wc -l | tr -d ' ')"
assert_ok   "teardown" rsdev teardown
assert_eq   "system folders are empty" "" "$(system_files)"
assert_contains "address removed" "ifconfig lo0 -alias 127.0.0.2" "$(calls)"
assert_eq   "no job left" "" "$(find "$STUB_STATE" -name 'job.*')"
assert_ok   "keeps app state" test -f "$RSDEV_VAR/apps/demo"
assert_fail "unknown option" rsdev teardown --all
rm "$STUB_STATE/port.5356"
rsdev setup >/dev/null 2>&1
assert_ok   "purge with --yes" rsdev teardown --purge --yes
assert_fail "purge removes app state" test -e "$RSDEV_VAR/apps"
assert_ok   "purge keeps projects" test -d "$RSDEV_PROJECTS/demo"
assert_eq   "purge empties system folders" "" "$(system_files)"
assert_lacks "never uninstalls the mkcert authority" "-uninstall" "$(calls)"
report
