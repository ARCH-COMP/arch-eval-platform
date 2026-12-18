# Operations

Shared deployment, security, scheduler, administration, and backup guidance lives in the
[core documentation](https://github.com/TUMcps/core-eval-platform/tree/main/docs). This
page contains only ARCH repository specifics.

## Local development

Clone recursively and start the Compose stack:

```bash
git clone --recurse-submodules https://github.com/ARCH-COMP/arch-eval-platform.git
cd arch-eval-platform
docker compose up --build
```

The frontend is available at `http://localhost:5174`. The backend container runs migrations,
initializes runtime settings, and starts Django. The first signup becomes the enabled admin.

The stack uses PostgreSQL, the shared frontend from the pinned `core` submodule, a persistent
data volume, and `local_docker` workers. It mounts the host Docker socket so the backend can
create worker containers.

## Dedicated Docker worker

For `remote_docker`, run the worker service from the same pinned repository version on the
worker machine:

```bash
docker compose run --rm -p 9001:9001 backend \
  python deploy/manage.py worker_service --host 0.0.0.0 --port 9001 --no-auth
```

`--no-auth` is only for a local development machine. Anywhere else the service needs a
`WORKER_TOKEN` (the same value in the website's environment), see
[`deploy/production/README.md`](../deploy/production/README.md). Then select `remote_docker` in
Admin > Settings and configure the global worker address or a user-specific override. Restrict
the worker service to trusted network access; it has a token but no TLS.

## Production deployment (cpsvm13 + Glados)

The live ARCH site runs on two machines:

| Part | Machine | Folder | Compose project |
| --- | --- | --- | --- |
| Website (Postgres, backend, frontend, SSH tunnel) | `cpsvm13.cit.tum.de` | `~/arch-eval-platform` | `arch-comp` |
| Worker (`worker_service`, starts one container per submission) | `glados.cps.in.tum.de` | `/home/gupe/arch-eval-platform` | `arch-comp` |

```
browser ──https──▶ host proxy (arch-caddy) ──▶ frontend / backend (cpsvm13)
backend ──▶ worker-tunnel ──ssh -L──▶ Glados 127.0.0.1:9001   (worker_service)
backend ──ssh -J Glados──▶ job container 172.30.x.x            (per-step scripts)
job container ──ROOT_URL──▶ /update callbacks
```

The worker service has no authentication and controls Docker, so it only listens on
Glados' loopback. The website reaches it, and the job network, through SSH as the worker
account, using a key that is limited to forwarding
(`restrict,port-forwarding,command="/bin/false"` in `~/.ssh/authorized_keys`). Website and worker must run the
same pinned `core` version (`git -C core rev-parse HEAD` on both).

### Worker (Glados)

Glados has Docker 20.10 and `docker-compose` 1.29 (no `docker compose`), and the account
must be in the `docker` group.

```bash
git clone --recurse-submodules https://github.com/ARCH-COMP/arch-eval-platform.git
cd arch-eval-platform
cp deploy/production/worker.env.example deploy/production/.env     # set WORKER_TOKEN
docker-compose -p arch-comp -f deploy/production/compose.worker.yml up -d --build
curl http://127.0.0.1:9001/health        # {"ok": true}
```

The container restarts automatically (`restart: unless-stopped`). Job containers are named
`arch-<id>` on the network `arch-comp-jobs` (`172.30.0.0/16`). To update:

```bash
git pull --ff-only && git submodule update --init
docker-compose -p arch-comp -f deploy/production/compose.worker.yml up -d --build
```

Other users' containers on Glados (`crw-*`, `cobra-*`, `onyx-*`, ...) are unrelated.

### Website (cpsvm13)

The website stack (Postgres, backend, built frontend, SSH tunnel) and the host proxy are
described in [`deploy/production/README.md`](../deploy/production/README.md) and
[`deploy/production/proxy/`](../deploy/production/proxy/). Everything the stack needs is in the
repository except the secrets, which are in `deploy/production/.env` and `deploy/production/ssh/`
on the machine.

### Old ARCH system (stopped, kept)

The former ARCH stack on cpsvm5 (`/opt/arch/submission-system`) and its Celery workers on
Glados (`arch-submission-worker`, `arch-unzip-worker`, started from
`/home/crwbot/submission-system/docker/prod`, plus `gitlab-runner-arch`) are stopped or
unused. They cannot serve this platform and were left untouched.

## CI and core updates

GitHub Actions runs ARCH tests, pinned core tests, frontend checks/build, Compose validation,
and a backend-image build. There is no GitLab runner requirement in the current repository.

The core engine is pinned as a submodule. Update it with:

```bash
core/scripts/bump-core.sh
git commit -m "chore: bump core"
```

When a change spans core and ARCH, merge the core change first, then bump the ARCH pin.

## ARCH checks after a change

1. Load a small category repository and confirm its benchmarks and instances are replaced
   as expected.
2. Run the example tool against at least one benchmark in each affected category.
3. Confirm live logs and partial result progress appear.
4. Download the completed task bundle and inspect the raw CSV.
5. Confirm AINNCS extra timing fields parse when applicable.
6. Confirm the worker is removed after shutdown.

## Current limitations

- No legacy ZIP upload or `submit.sh` compatibility layer.
- No MinIO secret-data injection.
- No automatic push of published submissions to the former repeatability repository.
- No separate conference-page generator.
- No repository-provided automated database backup job.
- The AWS adapter is not turnkey without deployment-supplied lifecycle scripts and cloud
  configuration.

## Security and maintenance

Secrets, rotation and updates of the production setup. The commands for the stack are in
[`deploy/production/README.md`](../deploy/production/README.md).

### Rules

- Nothing reachable from the network runs in development mode: no `npm run dev`, no
  `runserver`, no `DEBUG=True`, no default passwords. The production settings refuse to start
  with `SECRET_KEY=dev-insecure…` or `ALLOWED_HOSTS=*`.
- Only the host proxy publishes ports (80/443). The database, the Django admin and the
  worker service listen on the loopback of their machine and are reached through an SSH
  tunnel.
- The backend connects to Postgres as an unprivileged role, not as the superuser.
- The worker service needs `WORKER_TOKEN`. The worker account on the worker machine can
  only forward ports (`restrict,port-forwarding,command="/bin/false"`), not run commands.
- Secrets live in `.env` files (`chmod 600`) on the machine that uses them, never in the
  repository, in chats or in tickets. Every site has its own `WORKER_TOKEN`.

### Secrets

| Secret | Where | How to rotate |
| --- | --- | --- |
| `SECRET_KEY` | website `.env` | New value, recreate the backend. Everyone is logged out. |
| `WORKER_TOKEN` | website and worker `.env` | New value on both, restart both. |
| `POSTGRES_PASSWORD`, `APP_DB_PASSWORD` | website `.env` | `ALTER ROLE ... PASSWORD` in Postgres first, then `.env`, then recreate the backend. |
| `ssh/id_worker` | website `ssh/` | New key, replace the line in the worker's `authorized_keys`, recreate `worker-tunnel` and the backend. |
| Deploy keys, tokens of other services | website `.env` | Create a new one at the service, replace, revoke the old one. |

Rotate **all** of them, and reset user passwords (every account must set a new one), after a
suspected break-in. Rotating a secret does not remove an intruder: rebuild the machine from
the repository first. Otherwise rotate once a year, and whenever someone who knew a secret
leaves the project.

### Updates

| What | How often | How |
| --- | --- | --- |
| Python and npm libraries | weekly check, update when a fix exists | The `Dependency audit` workflow runs every Monday and fails when a library has a known vulnerability. Dependabot opens the update pull requests. Bump the `core` submodule in the site repositories afterwards. |
| Base images (`python`, `postgres`, `caddy`, `node`) | monthly | `docker compose ... pull && up -d --build` for the website (`docker-compose` on Glados). |
| Docker on the machines | with the operating system | `apt upgrade`. |
| Operating system | at least monthly, security updates automatically (`unattended-upgrades`) | Needs root: the administrators of the machine. Reboot for kernel updates. |
| Major versions (Django, Python, Node, Postgres) | before the old version runs out of support | Own pull request with the full test run. Django LTS: check <https://www.djangoproject.com/download/#supported-versions>. |

Keep website and worker on the same `core` commit.

### Reacting to an advisory

1. Is the vulnerable part used and reachable? Libraries for the development tools
   (`vite`, `vitest`, `eslint`) are only a risk if their dev server is reachable.
2. Update the library, run the tests (`pytest`, `npm test`, `npm run build`), deploy.
3. If the service was exposed to it, treat it as a break-in (rotation above).

### Logs

The host proxy writes an access log (`/data/access.log` in the `caddy_data` volume). Copy it
off the machine regularly: after a break-in the logs on that machine cannot be trusted.
Look at `docker ps` and at the open ports (`ss -tlnp`) from time to time: only 22, 80 and 443
should answer from outside.
