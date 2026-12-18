# Production deployment

Two machines: the **website** (Postgres, backend, built frontend) and the **worker** (runs one
Docker container per submission). The website reaches the worker through an SSH tunnel.

```
browser --https--> host proxy (arch-caddy, TLS) --> arch-web (Caddy: frontend, /api, /update) --> backend
backend --ssh -L--> worker 127.0.0.1:9001      worker service (starts job containers; needs WORKER_TOKEN)
backend --ssh -J worker--> job container 172.30.x.x     per-step scripts
job container --ROOT_URL--> /update callbacks
```

Never run the Vite dev server (`npm run dev`) or Django's `runserver` on a machine that is
reachable from the network. The production stack builds the frontend once (`npm ci && npm run
build`) and serves the files with Caddy, and runs the backend with gunicorn.


## Secrets

Every secret lives in a `.env` file on the machine that uses it. Nothing is committed.
Generate each one on its own: `openssl rand -hex 24` (hex only, they end up in URLs).

| Where | File | Secrets |
| --- | --- | --- |
| website | `deploy/production/.env` | `POSTGRES_PASSWORD`, `APP_DB_PASSWORD`, `SECRET_KEY`, `WORKER_TOKEN` |
| worker | `deploy/production/.env` | `WORKER_TOKEN` (the same value as on the website) |
| website | `deploy/production/ssh/` | `id_worker` (key for the worker account), `known_hosts`, `config` |

Use a different `WORKER_TOKEN` for every site. The stack refuses to start while one of them is
missing. Keep the files `chmod 600`.

## Worker (glados.cps.in.tum.de)

```bash
git clone --recurse-submodules <repository URL>
cd arch-eval-platform
cp deploy/production/worker.env.example deploy/production/.env    # set WORKER_TOKEN
chmod 600 deploy/production/.env
docker-compose -p arch-comp -f deploy/production/compose.worker.yml up -d --build
curl http://127.0.0.1:9001/health        # {"ok": true}
```

Authorize the website's `id_worker.pub` (below) in the worker account's `~/.ssh/authorized_keys`,
limited to forwarding, and without the right to run commands:

```
restrict,port-forwarding,command="/bin/false" ssh-ed25519 AAAA... arch-comp-web
```

`restrict` alone does not forbid running commands, `command="/bin/false"` does. Tunnels
(`ssh -N -L`, `ssh -J`) do not run a command, so they keep working.

## Website

The website machine has Docker Compose v2 (`docker compose`); Glados only has `docker-compose` 1.29.
Start the host proxy first (`proxy/`, it creates the `comp-proxy` network), then:

```bash
git clone --recurse-submodules <repository URL>      # in your home directory, no root needed
cd arch-eval-platform/deploy/production
cp .env.example .env                 # fill in the secrets
chmod 600 .env
mkdir -m 700 ssh && cp ssh_config.example ssh/config    # set the worker host and user
ssh-keygen -t ed25519 -N '' -f ssh/id_worker
ssh-keyscan glados.cps.in.tum.de > ssh/known_hosts
cd ../.. && docker compose -p arch-comp -f deploy/production/compose.web.yml up -d --build
```

The first account to sign up becomes the admin. In Admin > Settings turn on the scheduler and
submissions. The Django admin is only on the loopback of the website machine:
`ssh -L 8001:127.0.0.1:8001 <website host>`, then <http://localhost:8001/admin/>.

### Database

The backend does not use the Postgres superuser. `db-init/10-app-role.sh` creates the
unprivileged role `arch` (owner of the database `arch`) the first time the database volume is
empty. For an existing database volume the script does not run; create the role once by hand:

```bash
docker compose -p arch-comp -f deploy/production/compose.web.yml exec db psql -U postgres -d arch \
  -c "CREATE ROLE arch LOGIN NOSUPERUSER PASSWORD '<APP_DB_PASSWORD>'" \
  -c "ALTER DATABASE arch OWNER TO arch" -c "GRANT ALL ON SCHEMA public TO arch"
```
(If the role exists already, `ALTER ROLE arch NOSUPERUSER PASSWORD '...'` instead; the tables
it owns may need `ALTER TABLE ... OWNER TO arch`.)

## Rotating a secret

Change the value in the `.env`, then recreate the container(s) that use it:

- `SECRET_KEY`: all users are logged out. `docker compose -p arch-comp -f deploy/production/compose.web.yml up -d backend`
- `WORKER_TOKEN`: change it on the worker **and** the website, restart both.
- `APP_DB_PASSWORD`: `ALTER ROLE arch PASSWORD '...'` in Postgres first, then change the `.env` and recreate the backend.
- worker key: create a new `ssh/id_worker`, replace the line in the worker's `authorized_keys`, recreate `worker-tunnel` and the backend.

## Updating

```bash
git pull && git submodule update --init
docker compose -p arch-comp -f deploy/production/compose.web.yml up -d --build   # website
docker-compose -p arch-comp -f deploy/production/compose.worker.yml up -d --build  # worker
```

The website rebuilds the frontend on every `up`. Website and worker must run the same pinned
`core` (`git -C core rev-parse HEAD` on both). Update regularly: the libraries (`npm audit`,
`pip-audit`), the images (`docker compose ... pull`; `docker-compose` on Glados), Docker, and the operating system.
