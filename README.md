# odoo_dev_env

> One-command bootstrap for an Odoo development environment.
> Run it inside any folder of custom addons and you get a working Dockerized
> Odoo + Postgres + debugpy + VS Code attach config — no copy-pasting between
> projects, no hand-editing `docker-compose.yml`.

---

## Table of contents

1. [Why this exists](#why-this-exists)
2. [What it gives you](#what-it-gives-you)
3. [Quick start](#quick-start)
4. [Install options](#install-options)
5. [Flag reference](#flag-reference)
6. [Generated files](#generated-files)
7. [Daily workflow](#daily-workflow)
8. [Debugging with VS Code](#debugging-with-vs-code)
9. [Database modes](#database-modes)
10. [Odoo Enterprise](#odoo-enterprise)
11. [Customizing](#customizing)
12. [Troubleshooting](#troubleshooting)
13. [FAQ](#faq)
14. [Contributing](#contributing)
15. [License](#license)

---

## Why this exists

Every Odoo project repo ends up with the same boilerplate:

- `Dockerfile` extending `odoo:<version>`
- `docker-compose.yml` wiring ports, volumes, env
- `entrypoint.sh` that waits for Postgres and starts Odoo under `debugpy`
- `wait-for-psql.py`
- `conf/odoo.conf`
- `.env` with developer name, ports, DB credentials
- `.vscode/launch.json` to attach the debugger

Copy-pasting that across projects drifts. One project has a 2-year-old
`wait-for-psql.py`, another has the port hardcoded, a third forgot the
longpolling port. `odoo_dev_env` centralizes the templates and ships a
`bootstrap.sh` that materializes them — with placeholder substitution — into
whatever directory you point it at.

## What it gives you

- **Pattern B**: `FROM odoo:<version>` (official Docker Hub image). No local
  `.deb` packages, no Ubuntu-from-scratch builds. Works on any host with
  Docker.
- **debugpy on port 30XX** (`30 + ODOO_VERSION`), pre-wired to a VS Code
  `launch.json`.
- **Sensible port scheme**: web on `80XX`, longpolling on `90XX`, debug on
  `30XX`. Two projects can coexist without conflicts.
- **External or bundled Postgres** via a single flag.
- **Optional Enterprise mount** for users who have an Odoo Enterprise license.
- **Idempotent**: re-running without `--force` won't overwrite your edits.

## Quick start

```bash
# in any Odoo addons project folder
git clone https://github.com/luisferllub230/odoo_dev_env.git ~/repos/odoo_dev_env
~/repos/odoo_dev_env/bootstrap.sh --version 19
docker compose up --build
```

Open <http://localhost:8019>. Create a database. Done.

## Install options

### 1. Clone once, reuse forever (recommended)

```bash
git clone https://github.com/luisferllub230/odoo_dev_env.git ~/repos/odoo_dev_env
```

Now from any project directory:

```bash
~/repos/odoo_dev_env/bootstrap.sh
```

You can add an alias to your shell rc:

```bash
alias odoo-init='~/repos/odoo_dev_env/bootstrap.sh'
```

### 2. One-liner (no clone)

```bash
curl -fsSL https://raw.githubusercontent.com/luisferllub230/odoo_dev_env/main/bootstrap.sh \
  | bash -s -- --target "$(pwd)" --version 19
```

The script detects it has no `templates/` next to it and shallow-clones the
repo into a tmpdir, then cleans up.

### 3. Submodule

For teams who want the exact bootstrap version pinned in their project:

```bash
git submodule add https://github.com/luisferllub230/odoo_dev_env.git .odoo_dev_env
./.odoo_dev_env/bootstrap.sh
```

## Flag reference

```text
--target <dir>          Project dir to seed (default: $PWD).
--version <16|17|18|19> Odoo major version (default: 19).
--port <n>              Host port → 8069. Default: 80$VERSION.
--longpoll-port <n>     Host port → 8072. Default: PORT+1000.
--debug-port <n>        Host port → 3001 (debugpy). Default: 30$VERSION.
--db external|compose   External shared DB (default) or compose-bundled.
--db-host <ip>          External Postgres host. Default: 172.28.57.51.
--db-user <user>        Postgres user. Default: dev.
--db-password <pw>      Postgres password. Default: strong.password.
--developer <name>      Container prefix. Default: $USER.
--name <project>        Project slug. Default: basename of --target.
--enterprise            Also mount ./enterprise as an addons volume.
--force                 Overwrite existing files. Default skips.
--dry-run               Print actions, write nothing.
-h | --help             Show help.
```

## Generated files

After a bootstrap with defaults you get:

```text
<target>/
├── .env                     # filled-in copy of .env.example
├── .env.example             # template (safe to commit)
├── .gitignore               # created or augmented
├── .vscode/
│   └── launch.json          # VS Code debugpy attach config
├── Dockerfile               # FROM odoo:<version>
├── docker-compose.yml       # web + (optional) db service
├── entrypoint.sh            # wait for psql, exec odoo under debugpy
├── wait-for-psql.py         # used by entrypoint
├── conf/
│   └── odoo.conf            # addons_path, admin_passwd, …
└── requirements.txt         # extra pip deps (debugpy, …)
```

Existing files are left alone unless you pass `--force`. `bootstrap.sh` always
copies `.env.example` and creates `.env` only if absent (so re-runs don't
clobber your edited credentials).

## Daily workflow

```bash
# start
docker compose up --build

# follow logs
docker compose logs -f odoo

# install/upgrade a module from the host
docker compose exec odoo odoo -d <dbname> -u <module> --stop-after-init

# shell into the container
docker compose exec odoo bash

# tear down (filestore persists in the named volume)
docker compose down

# nuke filestore too
docker compose down -v
```

## Debugging with VS Code

1. `docker compose up --build` and wait for `HTTP service (werkzeug) running`.
2. Open the project in VS Code.
3. **Run and Debug** panel → select **Odoo: Remote Attach (debugpy)** → F5.
4. Set a breakpoint in any `.py` under the project root. Trigger the code path
   (web action, RPC, cron). Execution stops in the IDE.

Path mapping is:

| Host (your IDE)         | Container               |
|-------------------------|-------------------------|
| `${workspaceFolder}`    | `/mnt/extra-addons`     |

If breakpoints stay hollow, see [Troubleshooting](#troubleshooting).

## Database modes

### `--db external` (default)

`docker-compose.yml` only defines the `odoo` service. The container connects
to a Postgres reachable at `DB_PORT_5432_TCP_ADDR` (default `172.28.57.51`).
This is convenient when you run several Odoo projects against one shared dev
Postgres on your host or another VM.

Make sure your dev Postgres `pg_hba.conf` accepts connections from the docker
bridge subnet and that `listen_addresses = '*'` (or includes the bridge IP).

### `--db compose`

`bootstrap.sh --db compose` uncomments the `db` service in
`docker-compose.yml` and rewrites `.env` to point at it. You get a fully
self-contained stack — useful for a fresh laptop or CI.

## Odoo Enterprise

`odoo_dev_env` does **not** ship Enterprise (it's proprietary). If you have an
Enterprise checkout next to your project:

```text
my_project/
├── enterprise/      ← your private clone of odoo/enterprise
└── … addons …
```

run `bootstrap.sh --enterprise` and the script will:

- mount `./enterprise/` at `/mnt/extra-addons-enterprise` in the container.
- prepend that path to `addons_path` in `conf/odoo.conf`.

## Customizing

Anything `bootstrap.sh` writes is yours to edit. Re-runs preserve your
changes; pass `--force` only when you explicitly want to reset.

Common tweaks:

- **Extra Python deps** → add to `requirements.txt`, then
  `docker compose build --no-cache odoo`.
- **More addon paths** → edit `addons_path` in `conf/odoo.conf` and add the
  matching volume in `docker-compose.yml`.
- **Workers / limits** → uncomment the relevant lines in `conf/odoo.conf`.
- **Pin a specific Odoo nightly** → change the `ARG ODOO_VERSION` in the
  `Dockerfile` to e.g. `odoo:19.0.20250501`.

## Troubleshooting

### `Cannot connect to the Docker daemon`

You don't have permission to talk to Docker. Either `sudo usermod -aG docker
$USER && newgrp docker`, or prefix every command with `sudo`.

### Port already in use

Another Odoo project is running on the same port. Either stop it
(`docker compose down` in that project) or re-bootstrap this one with
`--port 8099`.

### `Database connection failure`

The entrypoint waited 30 s for Postgres and gave up. Check:

```bash
psql -h <DB_HOST> -U dev -d postgres   # from the host
docker compose exec odoo bash -c 'wait-for-psql.py --db_host $DB_PORT_5432_TCP_ADDR --db_port 5432 --db_user $DB_ENV_POSTGRES_USER --db_password $DB_ENV_POSTGRES_PASSWORD --timeout 5'
```

Most often: Postgres isn't listening on the bridge IP, or the password is
wrong, or a firewall blocks the port.

### Breakpoints in VS Code don't bind

- Confirm the debug port in `.env` matches `launch.json`.
- The Odoo log should show `Debugger listening on 0.0.0.0:3001`. If not, the
  image was built before `debugpy` was in `requirements.txt` — rebuild:
  `docker compose build --no-cache odoo`.
- `justMyCode: true` skips library frames; flip to `false` to step into Odoo
  core.

### Changes to Python don't reload

Odoo only re-imports on restart unless you pass `--dev=reload`. Quickest fix:

```bash
docker compose restart odoo
```

Or run with dev mode by adding `command: ["odoo", "--dev=reload,qweb,xml"]` to
the `odoo` service in `docker-compose.yml`.

## FAQ

**Why not just one big docker-compose template?**
Because every project needs its own ports, name, addons paths. Templating +
a small script is more honest than a giant compose file with 20 env vars.

**Why Pattern B (`FROM odoo:19.0`) and not the Ubuntu + `.deb` flow?**
- No local `.deb` artifact to keep in sync with version.
- Smaller image, faster pulls, no apt madness in the Dockerfile.
- Anyone can clone the repo and build — no "ask me for the `.deb`".

**Can I use this with Odoo.sh?**
Yes for local dev. The generated stack matches the Odoo.sh runtime closely
enough that modules tested locally usually deploy clean. The `.deb`-based
flow is closer 1:1 with Odoo.sh's Ubuntu base, so if you hit a discrepancy
file an issue.

**Does it touch my git history?**
Only `.gitignore` (appends a small snippet if not already there). Everything
else is plain files in your working tree.

## Contributing

Issues and PRs welcome. Keep:

- One concern per PR.
- Templates idempotent (the script must be safe to re-run).
- README in sync with new flags.

## License

MIT — see [LICENSE](LICENSE).
