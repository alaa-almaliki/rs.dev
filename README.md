# rs.dev

Runs Laravel Rust apps on a Mac at `https://<app>.rs.test`, with trusted HTTPS, hot reload and Postgres. It works beside Harbor, which stays for PHP, and shares nothing with it.

The reasons behind it are in the [design](docs/superpowers/specs/2026-12-23-rs-dev-design.md).

## Requirements

- macOS on Apple Silicon
- nginx, dnsmasq and mkcert from Homebrew
- Docker with Compose
- nvm, with Node 22.18+, 24.11+ or 26+

`bin/rsdev doctor` checks these and says how to fix what is missing. Rust and the Laravel CLI are installed for you, inside `toolchain/`.

## Start

```sh
cd /Users/alaa/rs.dev
./bin/rsdev setup       # once; asks for your password
./bin/rsdev new demo    # creates https://demo.rs.test and starts it
```

`setup` prints the line that puts `rsdev` on your PATH. The commands below assume you added it.

After a restart of the Mac no app is running. Start the ones you want with `rsdev up <app>`.

## Commands

| Command | What it does |
|---|---|
| `rsdev setup` | Install the address, DNS, nginx and tools. Safe to run again, and repairs them |
| `rsdev doctor` | Check everything and report fixes, changing nothing |
| `rsdev new <app>` | Create an app, migrate it and start it |
| `rsdev init <app>` | Set up an app you have put in `projects/` |
| `rsdev up <app>`, `rsdev down <app>` | Start or stop an app |
| `rsdev status` | Show apps, ports, memory and disk |
| `rsdev logs <app> [server\|queue\|vite]` | Follow the logs. Ctrl-C stops |
| `rsdev laravel <app> <args>` | Run the app's console commands, such as `migrate` |
| `rsdev cargo <app> <args>`, `rsdev npm <app> <args>` | Run Cargo or npm with the app's versions |
| `rsdev shell <app>` | Open a shell in the app, with its tools |
| `rsdev env <app>` | Print the tools' paths |
| `rsdev db <app>` | Open the app's database in `psql` |
| `rsdev db <app> dump [file]` | Back it up, by default to `var/backups/` |
| `rsdev db <app> restore <file>` | Replace it with a backup. A backup that fails to load changes nothing |
| `rsdev db <app> reset` | Empty it and migrate |
| `rsdev skill [app]` | Refresh the agent skill in one app, or in all of them |
| `rsdev clean <app>` | Delete build files, about 1.5 GB per app |
| `rsdev remove <app> [--purge]` | Unregister an app. `--purge` also deletes its database |
| `rsdev teardown [--purge]` | Uninstall. See below |

Commands that delete data ask first; `--yes` answers for you. Nothing ever deletes `projects/<app>`.

App names use lowercase letters, numbers and hyphens, and can't end in a hyphen and a number: `shop2`, not `shop-2`. That form is used for the databases that `cargo test` makes.

## App settings

Each app has a `.rsdev/rsdev.yml`, to commit with its code:

```yaml
framework: laravel-rust
queue: true
vite: true
services: { postgres: true, redis: false }
```

Run `rsdev down <app>` and `rsdev up <app>` after changing it.

- **Postgres** is shared. Each app has its own database and user, and can't open the others'. It listens on `127.0.0.1:30000`; the address and password are in the app's `.env`, as `DATABASE_URL`.
- **Redis** is off until you set `redis: true`. Each app gets two numbered databases of its own on `127.0.0.1:30001`. To use it, also set `CACHE_STORE`, `SESSION_DRIVER` or `QUEUE_CONNECTION` to `redis` in the app's `.env`.
- Both run only while an app that needs them is running.

In `.env`, rs.dev changes only `APP_URL`, `SERVER_HOST`, `SERVER_PORT`, `DATABASE_URL` and `REVERB_SERVER_HOST`, and with Redis on `REDIS_URL`, `REDIS_DB` and `REDIS_CACHE_DB`.

### Bringing an existing app

Put it in `projects/<app>` and run `rsdev init <app>`. If it has its own database, that stays; `rsdev init <app> --use-postgres` switches it to a new, empty one. `init` also prints a line to add to `src/app.rs`, without which the app builds `http://` links.

## Coding agents

`rsdev new` and `rsdev init` add a skill to the app, in `.claude/skills/rsdev` for Claude Code and `.agents/skills/rsdev` for other agents. It tells them to use `rsdev` for commands, tests, logs and the database. Commit it with the app.

An existing copy is never overwritten by `init`. After changing `ai/skills/rsdev`, run `rsdev skill` to replace the copies.

## Editors

Rust isn't on your normal PATH, so an editor needs to be told where it is. `rsdev env <app>` prints the paths to `cargo` and the Rust toolchain. Or start the editor from inside `rsdev shell <app>`.

## Troubleshooting

| What you see | What to do |
|---|---|
| "Rebuilding…" for more than a few seconds | The build probably failed: `rsdev logs <app> server`. Fix the code and the page comes back by itself |
| `status` says "not answering" | The same |
| The page loads without styles | `rsdev logs <app> vite` |
| "This site can't be reached" | `rsdev doctor`, then `rsdev setup` |
| Port already in use | `rsdev up` names the program using it. Stop that program, then try again |

## Uninstall

`rsdev teardown` removes everything outside this folder: two services in `/Library/LaunchDaemons`, one in `~/Library/LaunchAgents`, `/etc/resolver/rs.test` and the address `127.0.0.2`. Databases, ports and passwords are kept, so `rsdev setup` picks up where you left off.

`rsdev teardown --purge` deletes those too. Your code in `projects/` always stays.

## Development

`./test/run.sh` runs the tests, and `./test/run.sh <name>` one file of them. They use stand-ins for `sudo`, `launchctl`, Docker and nginx, so they don't change the Mac.
