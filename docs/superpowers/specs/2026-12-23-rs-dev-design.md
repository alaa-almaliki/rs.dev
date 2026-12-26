# rs.dev: local platform for Laravel Rust

23 December 2026 · Approved · Built and accepted on 26 December 2026. The text below is the design as approved before building.

## Summary

rs.dev runs Laravel Rust apps on a Mac at `https://<app>.rs.test`, with trusted HTTPS, hot reload and Postgres. It is a separate tool from Harbor, which stays exclusively for PHP, and both run at the same time.

The first user is a new Laravel Rust app. A throwaway test on 23 December ran one behind nginx with trusted HTTPS and live React updates in Chrome. The dedicated address and domain chosen here were not part of that test, so they are checked first.

## Goals

- One command creates an app; one starts it at a clean HTTPS address.
- rs.dev and Harbor run together, and neither depends on the other.
- Uninstalling restores the Mac to how it was.
- Low memory: an app uses nothing until started, and the database stops with the last app.

**Not in the first version:** other Rust frameworks, production deployment, Linux or Windows, public sharing links, MySQL, and moving PHP apps to Rust.

**It has failed if** it changes Harbor's files or behaviour, replaces the PHP `laravel` command, or exposes anything to the local network.

## Rules

Carried over from Harbor:

1. Listen on loopback only, never `0.0.0.0`.
2. App code stays on the Mac. Containers hold only their own data.
3. The app's manifest is the source of truth; generated config can always be rebuilt. Allocated ports and database passwords are saved state, not generated config.
4. Every command is safe to run twice, and every install step has an undo.
5. Announce and explain every use of `sudo`.
6. Never write into Homebrew's config folders or edit shell profiles.
7. Deleting data needs confirmation or `--yes`. No command ever deletes an app's source code.

## Approaches considered

**Where Rust support lives**

| Option | Trade-off | Decision |
|---|---|---|
| Add a proxy runtime to Harbor | Least new code, but Harbor stops being PHP-only | Rejected by the owner |
| Separate tool | Some duplicated code, full independence | **Chosen by the owner** |

**How it shares the Mac with Harbor**, which holds `127.0.0.1` ports 80 and 443 and the `.test` domain

| Option | Trade-off | Decision |
|---|---|---|
| Own loopback address and `rs.test` | Clean URLs, both tools run together; more setup, with `sudo` | **Chosen by the owner** |
| Own port, such as `:8443` | Simpler setup, but the port is in every URL | Rejected |
| One tool at a time | Clean URLs, but Harbor must stop for Rust work | Rejected |

## How it works

### Network

A browser request for `https://myapp.rs.test` takes this path:

1. macOS sends the lookup to rs.dev's dnsmasq (`127.0.0.1:5356`), because `/etc/resolver/rs.test` is a closer match than Harbor's `/etc/resolver/test`.
2. dnsmasq answers `127.0.0.2` for every name under `rs.test`.
3. rs.dev's nginx, on `127.0.0.2` ports 80 and 443, handles HTTPS and forwards to the app on its own `127.0.0.1` port.
4. The page loads its scripts and live updates from Vite, at the same hostname on the app's Vite port.

macOS only has `127.0.0.1` by default, so a small system service adds `127.0.0.2` at startup. If nginx starts first, launchd retries it until the address exists.

**System changes needing `sudo`, all removed by `rsdev teardown`:**

- `/Library/LaunchDaemons/dev.rs.loopback.plist`, which runs `/sbin/ifconfig lo0 alias 127.0.0.2`
- `/Library/LaunchDaemons/dev.rs.nginx.plist`, because ports 80 and 443 need root
- `/etc/resolver/rs.test`

nginx also needs `sudo` to reload when an app is added or removed. dnsmasq runs as a normal user service.

**Certificates:** each app gets its own, covering `<app>.rs.test` and `*.<app>.rs.test`, issued by the mkcert authority already installed. Teardown never removes that authority, because Harbor uses it too.

### App processes

`rsdev up` starts three processes from the app's own npm scripts:

| Process | Command | Notes |
|---|---|---|
| Server | `npm run dev:server` | Rebuilds and restarts on Rust edits |
| Queue worker | `npm run dev:queue` | Can be turned off in the manifest |
| Vite | `npm run dev:vite -- --host <app>.rs.test --port <port> --strictPort` | Given the app's certificate through `VITE_DEV_SERVER_KEY` and `VITE_DEV_SERVER_CERT` |

- launchd runs each one from a file inside rs.dev, so nothing starts at login. `rsdev down` also checks for leftover child processes and stops them, because launchd only cleans up those in the same process group.
- `laravel dev` is not used, because it starts Vite as plain HTTP on `localhost`.
- A Rust edit took about 4.5 seconds to go live in the test, with 502 errors meanwhile. nginx shows a "Rebuilding" page that retries instead. API requests get a plain 503.
- After a failed build, that page points to `rsdev logs <app>`.

### App settings

rs.dev updates only these keys in the app's `.env`, leaving everything else alone:

`APP_URL`, `SERVER_HOST`, `SERVER_PORT`, `DATABASE_URL`, `REVERB_SERVER_HOST`, and, when Redis is on, `REDIS_URL`, `REDIS_DB` and `REDIS_CACHE_DB`.

The app must also trust nginx, or it builds `http://` links. For new apps, rs.dev adds `middleware.trust_proxies(["127.0.0.1"])` to `src/app.rs`. For existing apps it prints the line to add, and never edits their code.

If an existing app's `DATABASE_URL` points somewhere other than the Laravel default, `init` leaves it alone and says so. `rsdev init <app> --use-postgres` switches it to a new, empty rs.dev database; it never copies data.

### Services

- **Postgres 17:** one shared Docker container on `127.0.0.1:30000`, with a separate database and user per app. It starts with the first app and stops with the last. Data is kept in a Docker volume.
- **Redis:** off by default, because Laravel Rust uses the database for cache, sessions and queues. When an app turns it on, it runs on `127.0.0.1:30001`, and each app gets two numbered Redis databases of its own.
- **Mail:** goes to the app's log. Laravel Rust 0.5 can send through Resend or Amazon SES but has no SMTP mailer, so a local inbox such as Mailpit would receive nothing.
- **Reverb (WebSockets):** later. `REVERB_SERVER_HOST` is set to `127.0.0.1` from the start, because its default of `0.0.0.0` would expose it to the network.

App ports start at 30100, ten per app: the first for the server, the second for Vite. Harbor's ports start at 20000.

### Rust tools

- Rust, Cargo and the Laravel CLI live in `rs.dev/toolchain`. The PHP `laravel` command is unaffected.
- Each app pins its Rust version in a `rust-toolchain.toml` file, which rustup follows automatically.
- Node comes from the existing nvm install, following the app's `.nvmrc`, otherwise nvm's default. Laravel Rust needs Node 22.18+, 24.11+ or 26+.
- Editors can't see this private Rust install by themselves. `rsdev env <app>` prints the paths to give them.
- Build files took 1.5 GB for a nearly empty app. `rsdev status` shows their size and `rsdev clean` removes them.

### Folders

```
/Users/alaa/rs.dev/
  bin/rsdev        the command
  lib/             bash modules
  templates/       nginx, dnsmasq, launchd, Docker
  test/            tests
  docs/            this design
  projects/<app>/  apps, each with its own git repo   (ignored by git)
  etc/ certs/ var/ generated config, keys, logs       (ignored by git)
  toolchain/       Rust, Cargo, Laravel CLI           (ignored by git)
```

rs.dev is written in bash that works with macOS's built-in version 3.2. It copies Harbor's proven patterns and shares no files with it.

## Commands and manifest

| Command | What it does |
|---|---|
| `rsdev setup` / `teardown` | Install or remove everything outside the folder |
| `rsdev doctor` | Check requirements and report fixes, without installing |
| `rsdev new <app>` | Create a Laravel Rust app with its default React frontend, configure and migrate it, then start it |
| `rsdev init <app>` | Set up an existing app already in `projects/` |
| `rsdev up` / `down <app>` | Start or stop an app |
| `rsdev status` | Show apps, processes, ports, memory and disk |
| `rsdev logs <app> [server\|queue\|vite]` | Follow logs |
| `rsdev laravel` / `cargo` / `npm <app> …` | Run a tool with the app's versions |
| `rsdev shell` / `env <app>` | Open a shell with the app's tools, or print their paths |
| `rsdev db <app> [shell\|dump\|restore\|reset]` | Work with the app's database |
| `rsdev clean <app>` | Delete build files |
| `rsdev remove <app>` | Unregister an app; `--purge` also deletes its database, never its code |

`rsdev setup` prints the line that adds `rsdev` to the PATH and leaves adding it to the user. Teardown keeps databases, ports and passwords, so a later `setup` picks up where it left off. `teardown --purge` deletes those too, but never `projects/`.

Each app has a committed manifest at `.rsdev/rsdev.yml`:

```yaml
framework: laravel-rust
queue: true
vite: true
services: { postgres: true, redis: false }
```

App names use lowercase letters, numbers and hyphens. Allocated ports and database passwords stay in `var/`, outside the app's git repo, and survive a normal teardown.

## Risks and first checks

| Risk | Status | If it fails |
|---|---|---|
| `127.0.0.2` survives restart and sleep | Untested | Use `127.0.0.1:8443`, with rs.dev's own DNS still serving `rs.test` |
| `rs.test` overrides Harbor's `test` | Documented by macOS, untested here | Use a domain outside `.test` |
| Safari accepts the certificates and Vite connection | Untested; Chrome worked | Send Vite through nginx |
| Stopping an app leaves processes behind | Seen when stopping `laravel dev` by hand | Planned for: `down` checks and stops leftovers |
| Laravel Rust changes before 1.0 | Expected: four minor versions in December | Pin versions per app, keep Laravel-specific code in one module |

The first check needs the owner present for `sudo`, Safari and a restart, and is fully undone afterwards. Harbor's sites must keep working throughout. **If a check fails, work stops and the owner chooses the fallback**, because each one changes URLs or setup.

The 23 December test used Laravel CLI 0.5.5, `laravel-rust` 0.5.0, Rust 1.100.1 and Node 22.21.1. The script names and settings in this design come from that app, so check them again if those versions change.

## Build order

1. **Prove the network:** the `127.0.0.2` address, DNS and HTTPS beside a running Harbor, in Chrome and Safari, including after a restart. Nothing else starts until this passes.
2. **Foundation:** `setup`, `teardown` and `doctor`.
3. **Run an app:** toolchain, `init`, `up`, `down`, `logs`, `status`, and Postgres.
4. **Create an app:** `new`, including settings and migration.
5. **Everyday tools:** `db`, `clean`, `shell`, `env`, `remove`, Redis.

Each step ends with automated tests and a check that `harbor doctor` still passes.

**Done means:** `rsdev new demo` opens a working `https://demo.rs.test` while a Harbor site stays up, a React edit appears without a refresh, a Rust edit goes live by itself, and `rsdev teardown` leaves no service, resolver file or address behind.

## Defaults open to change

These were chosen in this design, not by the owner:

- The command is called `rsdev`.
- Apps live inside `rs.dev/projects`, as in Harbor.
- All apps share one Postgres server, to save memory.
- MySQL, Reverb and public sharing wait for a later version.
- `--purge` deletes databases but never source code.
- `init` leaves an existing app's own database settings alone.

**Left to the builder:** module layout, the wording and look of the "Rebuilding" page, log rotation, and test structure.
