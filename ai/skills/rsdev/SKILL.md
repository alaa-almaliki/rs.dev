---
name: rsdev
description: Use when working on this Laravel Rust app on a Mac where it is served at https://<app>.rs.test - running cargo, laravel, npm, tests or migrations, reading logs, using its database or Redis, changing .env or ports, or when a page shows "Rebuilding", a 502 or 503, or "laravel" or "cargo" is missing or behaves like PHP.
---

# Working in an rs.dev app

rs.dev serves this app at `https://<app>.rs.test`, where `<app>` is the name of the app's folder. Its Rust, Laravel CLI and Node versions are private to rs.dev, so **run every tool through `rsdev`**. This replaces the bare `cargo`, `laravel` and `npm` commands in `AGENTS.md` and other docs: here, bare `cargo` is missing and bare `laravel` may be PHP's.

| Instead of | Run |
|---|---|
| `cargo test posts` | `rsdev cargo <app> test posts` |
| `laravel migrate` | `rsdev laravel <app> migrate` |
| `npm run types:check` | `rsdev npm <app> run types:check` |

If `rsdev` isn't found, use `../../bin/rsdev` from the app's top folder. Commands about an app always need its name, whichever folder you are in.

## Running the app

```bash
rsdev status        # is it running, and on which ports?
rsdev up <app>      # start the server, queue worker, Vite and Postgres
rsdev down <app>    # stop them
```

While it runs, saving is enough: React edits appear at once, Rust edits rebuild in a few seconds. Don't start `cargo run`, `npm run dev`, `laravel dev` or `queue:work` yourself; they would be second copies.

Check a page with `curl -s -o /dev/null -w '%{http_code}\n' https://<app>.rs.test/`.

## Logs, and a page stuck on "Rebuilding"

The build has probably failed. The compiler's error is in the server log:

```bash
tail -n 80 ../../var/log/<app>/server.log     # also queue.log and vite.log
```

The run before the last start is in `server.log.1`.

Fix the code and the page returns by itself. `rsdev logs <app>` follows the logs and never exits, so it suits a person, not an agent.

## Database

```bash
rsdev laravel <app> migrate                       # run new migrations; migrate:status lists them
rsdev laravel <app> db:seed                       # run the seeders
echo '\dt' | rsdev db <app>                       # psql, as the app's own user
rsdev db <app> dump                               # back up to rs.dev's var/backups/
rsdev db <app> restore <file>                     # replace it with a backup
rsdev db <app> reset                              # empty it and migrate; doesn't seed
```

`restore` and `reset` need the app stopped with `rsdev down <app>` first. The database commands start Postgres themselves when it's needed. Tests use their own copies of the database, never the app's data.

If `rsdev db` says the app uses its own database, rs.dev doesn't manage it: see `DATABASE_URL` in `.env`.

## Settings

`.rsdev/rsdev.yml` says what runs: `queue`, `vite`, and `services: { postgres: true, redis: false }`. After changing it, run `rsdev down <app> && rsdev up <app>`.

For Redis, set `redis: true` there, and in `.env` set whichever of `CACHE_STORE`, `SESSION_DRIVER` and `QUEUE_CONNECTION` should use it to `redis`.

rs.dev writes these `.env` keys on every `up`, so editing them doesn't last: `APP_URL`, `SERVER_HOST`, `SERVER_PORT`, `REVERB_SERVER_HOST`, and with Redis on `REDIS_URL`, `REDIS_DB` and `REDIS_CACHE_DB`. The app's address is always `https://<app>.rs.test`; its port is only for nginx.

## Ask the user first

- **Deleting data:** `db reset`, `db restore`, `migrate:fresh`, `remove --purge` and `teardown --purge`. `--yes` skips the confirmation, so add it only when the user has asked for that data to be deleted, and run `rsdev db <app> dump` before it.
- **Commands that ask for the user's password:** `setup`, `teardown`, `new`, `init` and `remove`. Give the user the command to run in their own terminal.

When something outside the app looks broken, `rsdev doctor` checks everything, changes nothing, and names the fix.
