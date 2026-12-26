# Network probe results

Task 1 of the [rs.dev plan](2026-12-23-rs-dev.md). **Status: passed, 25 December 2026.** The network design stands and no fallback is needed.

Installed 23 December 2026 on macOS 26.6.2.

| Check | Result |
|---|---|
| `probe.sh check` (11 checks), 25 December 10:40 | Pass |
| Same checks after sleep | Pass: the Mac slept several times after the install, and the same dnsmasq and nginx processes were still serving |
| Chrome 159.0.8154.113: page, certificate, live text, Harbor site | Pass |
| Safari 26.6.2: page, certificate, live text, Harbor site | Pass (owner; the log shows the 10:44 visit) |
| `probe.sh check` after a Mac restart, 25 December 10:51 | Pass, 11 of 11. The first run failed on `drahem.test` (500) because Harbor's Docker containers had been stopped just after startup, cause unknown; it passed once they were started again |
| Chrome and Safari after a restart | Pass: the owner reported both fine. Logs show both loaded the page over trusted HTTPS by 10:55:28 and held live connections to Vite when the text was changed at 10:55:31; the change on screen after the restart was not separately observed |
| `probe.sh down` restores the baseline | Pass: `baseline restored`, 25 December |
