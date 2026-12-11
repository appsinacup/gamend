---
icon: hero-cloud-arrow-up-solid
---

# Deployment

Deploy your own gamend instance using the starter repository. The quickest path is Docker Compose: clone, configure, and run. If you want a full Elixir host app that you can edit directly, see the [Elixir App Starter](/docs/elixir-app-starter) guide.

There are three supported starting paths:

- [Download and run](/docs/standalone): one download and a project folder of your theme, pages and plugins, with nothing else to install (macOS on Apple silicon, Linux)
- Docker starter: fastest path to running a server with minimal code changes
- Elixir app starter: best path when you want to own the host app, routes, branding, and runtime policy in code

## What each project owns

The repository is split by responsibility. Treat host as the runtime shell you customize, and core/web as reusable packages that you update from upstream.

| Project | Owns | Typical changes |
|---|---|---|
| gamend_core | Shared domain logic, Ecto schemas, contexts, and upstream migrations | New shared features, shared data model changes, reusable business rules |
| gamend_web | Shared controllers, LiveViews, channels, components, and shared frontend source | Reusable API/UI behavior that multiple hosts should inherit |
| gamend_host | The runnable app: router, endpoint boot, supervision tree, env/config, branding, docs, startup scripts, and host-only migrations | Routes you add or remove, deployment policy, assets, host-owned pages, integrations, and data that only your host needs |

## Host-only migrations

Put upstream shared schema changes in gamend_core, but put host-specific tables or columns in priv/repo/migrations at the repository root. The host migration command runs both core and host paths together.

```bash
mix ecto.gen.migration add_custom_host_table --migrations-path priv/repo/migrations

mix db.migrate
```

Migration versions from core and host are sorted together, so give host migrations a normal timestamp and keep host-only schema/modules in the host project unless you intentionally want to upstream them into core.

## Clone the Docker starter repository

The starter repo contains a pre-configured Docker Compose setup. The default `docker-compose.yml` runs one app service on SQLite, with the database file kept in `./db`. PostgreSQL and Redis are in `docker-compose.multi.yml`; see [PostgreSQL setup](/docs/postgresql-setup) and [Cache setup](/docs/cache-setup).

```bash
git clone https://github.com/appsinacup/gamend_starter.git
cd gamend_starter
```

## Configure environment variables

Copy the example environment file and edit it to set your secrets and configuration.

```bash
cp .env.example .env
```

Key variables to set:

| Variable | Description |
|---|---|
| GAMEND_AUTH_SECRET_KEY_BASE | Secret of at least 64 characters for session signing. Generate with: mix phx.gen.secret |
| GAMEND_DB_URL | PostgreSQL connection string. Only for a Postgres build (`GAMEND_DB_ADAPTER=postgres` build arg); the default SQLite compose needs none |
| GAMEND_HTTP_HOST | Your public hostname (e.g. play.example.com) |
| GAMEND_AUTH_GUARDIAN_SECRET_KEY | Secret for signing JWT API tokens |

See the .env.example file for the full list of available environment variables including OAuth providers, email, rate limiting, and more.

## Start the server

Start everything with Docker Compose:

```bash
docker compose up -d
```

The server will be available at http://localhost:4000 by default. Database migrations run automatically on startup.

The `Dockerfile` is generated (`mix gamend.gen.dockerfile`) and has two targets. A bare `docker build .` builds `release`, an OTP release on the small runtime image; `full` is the builder running `mix phx.server`. The compose files name theirs (`target: full`), and `docker-compose.release.yml` switches it to `release`.

## Verify the deployment

Check that the server is running:

```bash
curl http://localhost:4000/api/v1/health

docker compose logs -f app
```

## Production recommendations

- Enable HTTPS with automatic certificate renewal (see below)
- Set GAMEND_HTTP_HOST to your actual domain
- Configure OAuth providers for social login (see the [Authentication](/docs/authentication) guides)
- Enable email delivery via SMTP for confirmation emails, sign-in links and notifications
- Set up Redis for distributed caching when running multiple instances (see [Scaling](/docs/scaling))
- Review rate limiting settings for your expected traffic

## Data retention

A sweep runs every 6 hours (`GAMEND_RETENTION_INTERVAL_HOURS`) and prunes
tables that would otherwise grow forever; the classes that hold live state
(offline lobby and party seats, abandoned lobbies and parties) are swept every
minute (`GAMEND_RETENTION_LIVE_INTERVAL_SECONDS`).
Each class has its own window; `0` keeps that class forever. The current values
and their variables are in the [Settings](/docs/settings) guide
under **Retention**; the last run and its per-class counts are on
Admin -> Retention, which can also sweep on demand.

Two rules worth knowing before you tune them:

- A lobby is deleted only when nobody in it has been seen for the window, so
  a reconnect always saves one. Ending a match is not itself a reason to delete:
  a game that ends one deletes its own lobby.
- Expired sessions and magic-link tokens are always pruned on their own
  validity and are not configurable.

### Accounts

Accounts are swept too, on their own three windows.

**Anonymous accounts** - those created by `POST /api/v1/login/device`, holding
nothing but a device id - are deleted after
`GAMEND_RETENTION_ANONYMOUS_USERS_DAYS` (default `90`) of inactivity. They cost
one unauthenticated request to create and cannot be emailed, so this sweep is on
by default; without it the only bound on how much a bot accumulates is how long
it keeps asking.

**Accounts whose only identity is an email never confirmed** are deleted after
`GAMEND_RETENTION_UNCONFIRMED_USERS_DAYS` (default `30`) of inactivity.

**Accounts with a real identity** (a confirmed email address or a linked
sign-in provider) are only swept if you opt in with
`GAMEND_RETENTION_INACTIVE_USERS_DAYS`, which defaults to `0`. If you turn it
on, `730` matches what Google and Microsoft use for consumer accounts. A warning
email goes out `GAMEND_RETENTION_INACTIVE_USERS_WARN_DAYS` (default `30`) before
the deletion date, and an account with an email address is never deleted until
that warning has actually been delivered - a mail outage postpones the deletion
rather than performing a silent one. Signing in resets the clock and invalidates
the warning. An account with no email address (a linked provider only) cannot be
warned, so it is deleted at the cutoff with no notice. A warn window of `0` does
the same for every account.

Two kinds of account are never swept on any window: admins, and anyone
holding a purchase or entitlement. Deleting an account also deletes its
stored objects, which nothing else reaches - object storage has no foreign key
to cascade.

## Moving to another host

A host deployed with `rebuild.sh` (`deploy/README.md` in the
[gamend repository](https://github.com/appsinacup/gamend)) writes what it needs
to move, from its checkout:

```bash
docker compose stop app
./rebuild.sh --no-pull --export /path/to/export
```

The export stops nothing itself and works with the app running or stopped. Stop
the app first for the last one, so no write lands after the copy.

| File | Contents |
|---|---|
| `.env` | The host's variables as they are, secrets included |
| `gamend.dump` | A Postgres database: `pg_dump -Fc` of the running `db` service (`DB_SERVICE` in `deploy.conf` names another) |
| `gamend.db` | A SQLite database, a whole copy |
| `files.tar` | The stored files, `storage/` inside. `EXPORT_FILES=0` in `deploy.conf` leaves them out |
| Anything else | What the app's `app_export DIR` function in `deploy.conf` writes |

Every file is mode 600. Keep the folder off shared disks and delete it after
the import.

A Postgres host moving to SQLite sets `EXPORT_DATABASE=sqlite` in
`deploy.conf`: in place of `gamend.dump` the export writes `gamend.db`, every
row of the running `db` copied through the schemas' own types
(`Gamend.Release.convert/3`), in a SQLite build of the checkout it makes first.
The two must be on the same migrations, so deploy the version you export.

Without `rebuild.sh`, the app copies its own SQLite database and stored files
into a folder, beside a running server too:

```bash
gamend export /path/to/export                               # the download
bin/my_app eval 'Gamend.Release.export("/path/to/export")'  # a release
mix host.export /path/to/export                             # an Elixir host
```

On Postgres these copy the stored files only: run `pg_dump -Fc` where the
database is, or, for a SQLite `gamend.db`, `Gamend.Release.convert/3` in a
release built with `GAMEND_DB_ADAPTER=sqlite`, `GAMEND_DB_SQLITE_PATH` naming a
file that does not exist yet:

```bash
bin/my_app eval 'Gamend.Release.convert("/path/to/export", url: "ecto://user:pass@host/db")'
```

Objects on S3 are not copied, since they are already off the host.
`--no-files` (`files: false` for a release) leaves the stored files out.

- **Restoring on your own host:**
  `docker compose exec -T db pg_restore --clean --if-exists --no-owner -U <user> -d <database> < gamend.dump`
- **Restoring on Gamend Cloud:** see
  [Moving to Gamend Cloud](/docs/moving-to-gamend-cloud).

## HTTPS

Gamend terminates TLS itself through Bandit, with no nginx or reverse proxy. Point
it at a certificate and it serves HTTPS on 443. The plain HTTP listener
(`GAMEND_HTTP_PORT`, default 4000) stays up to answer ACME challenges. Let's Encrypt only
ever connects on port 80, so port 80 must reach that listener: set
`GAMEND_HTTP_PORT=80`, or forward port 80 to 4000. Erlang's `:ssl` re-reads the
files from disk, so a renewal takes effect without a restart.

| Variable | Purpose |
|---|---|
| `GAMEND_TLS_CERTFILE` | Path to `fullchain.pem` (certificate + CA chain) |
| `GAMEND_TLS_KEYFILE` | Path to `privkey.pem` |
| `GAMEND_TLS_FORCE` | `true` redirects HTTP to HTTPS. Off unless set. HSTS is sent on every HTTPS response either way |
| `GAMEND_TLS_ACME_WEBROOT` | Directory the ACME challenge is served from |

Get a certificate with the server already running on HTTP and
`GAMEND_TLS_ACME_WEBROOT=/var/www/acme` set (the challenge is only served when
that or `GAMEND_TLS_CERTFILE` is set), so certbot can validate over the webroot:

```bash
sudo mkdir -p /var/www/acme
sudo certbot certonly --webroot --webroot-path /var/www/acme \
  --email admin@example.com --agree-tos --no-eff-email -d play.example.com
```

Then point the server at what certbot wrote and restart:

```bash
GAMEND_HTTP_HOST=play.example.com
GAMEND_TLS_CERTFILE=/etc/letsencrypt/live/play.example.com/fullchain.pem
GAMEND_TLS_KEYFILE=/etc/letsencrypt/live/play.example.com/privkey.pem
GAMEND_TLS_FORCE=true
GAMEND_TLS_ACME_WEBROOT=/var/www/acme
```

Certbot installs its own renewal timer, so there is nothing further to
schedule; `sudo certbot renew --dry-run` confirms it works.

### Docker setup

When running in Docker, mount the certificate directory and ACME challenge directory as volumes. Add these to your docker-compose.yml:

```yaml
# docker-compose.yml — add HTTPS support
services:
  app:
    ports:
      - "80:4000"
      - "443:443"
    environment:
      GAMEND_HTTP_HOST: play.example.com
      GAMEND_TLS_CERTFILE: /etc/letsencrypt/live/play.example.com/fullchain.pem
      GAMEND_TLS_KEYFILE: /etc/letsencrypt/live/play.example.com/privkey.pem
      GAMEND_TLS_FORCE: "true"
      GAMEND_TLS_ACME_WEBROOT: /var/www/acme
    volumes:
      - ./certbot/conf:/etc/letsencrypt:ro
      - ./certbot/www:/var/www/acme:ro
```

Run certbot on the host machine (not inside Docker). It writes to ./certbot/conf/ and ./certbot/www/ which are mounted into the container:

```bash
# 1. Create cert directories
mkdir -p certbot/conf certbot/www

# 2. Start the server (HTTP only — certs don't exist yet)
docker compose up -d

# 3. Get your first certificate (run on the HOST)
sudo certbot certonly \
  --webroot --webroot-path ./certbot/www \
  --email admin@example.com --agree-tos \
  -d play.example.com \
  --config-dir ./certbot/conf \
  --work-dir ./certbot/work \
  --logs-dir ./certbot/logs

# 4. Restart to enable HTTPS (cert files now exist)
docker compose restart app

# 5. Set up auto-renewal cron on the host (every 12 hours)
(crontab -l 2>/dev/null; echo "0 */12 * * * certbot renew --config-dir $(pwd)/certbot/conf --work-dir $(pwd)/certbot/work --logs-dir $(pwd)/certbot/logs --quiet") | crontab -
```

Renewed certs are picked up automatically, with no container restart needed.

### Environment variables reference

| Variable | Description | Default |
|---|---|---|
| GAMEND_TLS_CERTFILE | Path to fullchain.pem (certificate + CA chain) | — |
| GAMEND_TLS_KEYFILE | Path to privkey.pem | — |
| GAMEND_TLS_PORT | Port for HTTPS listener | 443 |
| GAMEND_TLS_FORCE | Redirect HTTP → HTTPS. HSTS is sent on every HTTPS response whether or not this is set | off |
| GAMEND_TLS_ACME_WEBROOT | Webroot directory for Let's Encrypt HTTP-01 challenges (same as certbot --webroot-path) | /var/www/acme when GAMEND_TLS_CERTFILE is set |

### Port 443 access

Binding to a port below 1024 (443, or 80 for ACME) requires root access or Linux capabilities. In Docker this works by default. On bare metal, grant the capability to `beam.smp`. It is not on `PATH`, so `which` does not find it; it lives under `erts-*/bin/` in the Erlang root (for a release, in the release directory):

```bash
ERL_ROOT=$(erl -noshell -eval 'io:format("~s", [code:root_dir()]), halt().')
sudo setcap 'cap_net_bind_service=+ep' "$ERL_ROOT"/erts-*/bin/beam.smp
```

Or use iptables to redirect port 443 to a higher port.
