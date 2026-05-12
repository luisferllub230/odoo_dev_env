#!/usr/bin/env bash
# odoo_dev_env / bootstrap.sh
# Drops a ready-to-run Odoo dev stack (Dockerfile + docker-compose + debugpy +
# VS Code launch config) into any Odoo addons directory.
#
# Run modes:
#   1. Local clone:   git clone … && cd odoo_dev_env && ./bootstrap.sh --target <dir>
#   2. One-liner:     curl -fsSL https://raw.githubusercontent.com/luisferllub230/odoo_dev_env/main/bootstrap.sh | bash -s -- --target $(pwd)
#
# See README.md for the full flag reference. `--help` prints it too.
set -euo pipefail

# --- Defaults ----------------------------------------------------------------
DEFAULT_DEVELOPER="$(whoami)"
DEFAULT_VERSION="19"
DEFAULT_PORT=""           # auto-derive from version when blank: 8019/8018/8017…
DEFAULT_LONGPOLL_PORT=""  # auto: ${PORT}+1000 if blank
DEFAULT_DEBUG_PORT=""     # auto: 3000 + version
DEFAULT_DB_MODE="external"
DEFAULT_DB_HOST="172.28.57.51"
DEFAULT_DB_USER="dev"
DEFAULT_DB_PASSWORD="strong.password"
DEFAULT_NAME=""           # auto: basename of --target

# --- Parsed values -----------------------------------------------------------
TARGET="$(pwd)"
VERSION="$DEFAULT_VERSION"
PORT="$DEFAULT_PORT"
LONGPOLL_PORT="$DEFAULT_LONGPOLL_PORT"
DEBUG_PORT="$DEFAULT_DEBUG_PORT"
DB_MODE="$DEFAULT_DB_MODE"
DB_HOST="$DEFAULT_DB_HOST"
DB_USER="$DEFAULT_DB_USER"
DB_PASSWORD="$DEFAULT_DB_PASSWORD"
DEVELOPER="$DEFAULT_DEVELOPER"
NAME="$DEFAULT_NAME"
ENTERPRISE=0
FORCE=0
DRY_RUN=0

# When piped via curl, the script lives in a temp path with no templates next
# to it. Detect and clone the repo into a tmpdir on demand.
REPO_URL="${ODOO_DEV_ENV_REPO:-https://github.com/luisferllub230/odoo_dev_env.git}"
REPO_REF="${ODOO_DEV_ENV_REF:-main}"

usage() {
    cat <<EOF
odoo_dev_env bootstrap

USAGE
  bootstrap.sh [flags]

FLAGS
  --target <dir>          Project dir to seed (default: \$PWD).
  --version <17|18|19>    Odoo major version (default: $DEFAULT_VERSION).
  --port <n>              Host port mapped to 8069 (default: 80\$VERSION).
  --longpoll-port <n>     Host port mapped to 8072 (default: PORT+1000).
  --debug-port <n>        Host port for debugpy (default: 30\$VERSION).
  --db external|compose   Use shared host Postgres (default) or compose-bundled.
  --db-host <ip>          External Postgres host (default: $DEFAULT_DB_HOST).
  --db-user <user>        Postgres user (default: $DEFAULT_DB_USER).
  --db-password <pw>      Postgres password (default: $DEFAULT_DB_PASSWORD).
  --developer <name>      Container prefix (default: \$USER).
  --name <project>        Project slug for container/volume (default: basename of target).
  --enterprise            Mount ./enterprise as an addons volume if it exists.
  --force                 Overwrite existing files. Default refuses to clobber.
  --dry-run               Print planned actions, write nothing.
  -h | --help             This help.

EXAMPLES
  # In current project, defaults:
  ./bootstrap.sh

  # Pick Odoo 17 on port 8017:
  ./bootstrap.sh --version 17

  # Self-contained Postgres (no host DB needed):
  ./bootstrap.sh --db compose

  # Pipe one-liner:
  curl -fsSL https://raw.githubusercontent.com/luisferllub230/odoo_dev_env/main/bootstrap.sh \\
    | bash -s -- --target \$(pwd) --version 19
EOF
}

# --- Flag parsing ------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --target)         TARGET="$2"; shift 2 ;;
        --version)        VERSION="$2"; shift 2 ;;
        --port)           PORT="$2"; shift 2 ;;
        --longpoll-port)  LONGPOLL_PORT="$2"; shift 2 ;;
        --debug-port)     DEBUG_PORT="$2"; shift 2 ;;
        --db)             DB_MODE="$2"; shift 2 ;;
        --db-host)        DB_HOST="$2"; shift 2 ;;
        --db-user)        DB_USER="$2"; shift 2 ;;
        --db-password)    DB_PASSWORD="$2"; shift 2 ;;
        --developer)      DEVELOPER="$2"; shift 2 ;;
        --name)           NAME="$2"; shift 2 ;;
        --enterprise)     ENTERPRISE=1; shift ;;
        --force)          FORCE=1; shift ;;
        --dry-run)        DRY_RUN=1; shift ;;
        -h|--help)        usage; exit 0 ;;
        *) echo "Unknown flag: $1" >&2; usage; exit 2 ;;
    esac
done

# --- Validation + derived defaults ------------------------------------------
case "$VERSION" in 16|17|18|19) ;; *) echo "Unsupported --version: $VERSION (use 16/17/18/19)" >&2; exit 2 ;; esac
case "$DB_MODE" in external|compose) ;; *) echo "Bad --db: $DB_MODE (use external|compose)" >&2; exit 2 ;; esac
[[ -z "$PORT"          ]] && PORT="80${VERSION}"
[[ -z "$LONGPOLL_PORT" ]] && LONGPOLL_PORT="$(( PORT + 1000 ))"
[[ -z "$DEBUG_PORT"    ]] && DEBUG_PORT="30${VERSION}"
TARGET="$(cd "$TARGET" 2>/dev/null && pwd || { echo "Target dir not found: $TARGET" >&2; exit 1; })"
[[ -z "$NAME" ]] && NAME="$(basename "$TARGET")"

# --- Locate template dir ----------------------------------------------------
# Two cases:
#   a) script is inside the repo  → templates/ next to it
#   b) script was piped via curl  → clone the repo into a tmpdir
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || pwd)"
TEMPLATES_DIR=""
CLEANUP_TEMPLATES=0
if [[ -d "$SCRIPT_DIR/templates" ]]; then
    TEMPLATES_DIR="$SCRIPT_DIR/templates"
else
    TMP="$(mktemp -d)"
    CLEANUP_TEMPLATES=1
    echo "→ fetching templates from $REPO_URL@$REPO_REF"
    git clone --depth 1 --branch "$REPO_REF" "$REPO_URL" "$TMP/repo" >/dev/null 2>&1 \
        || { echo "Failed to clone $REPO_URL" >&2; exit 1; }
    TEMPLATES_DIR="$TMP/repo/templates"
fi
trap '[[ $CLEANUP_TEMPLATES -eq 1 ]] && rm -rf "$TMP"' EXIT

# --- Helpers ----------------------------------------------------------------
log() { printf "  %s\n" "$*"; }
say() { printf "→ %s\n" "$*"; }

# render <src> <dest>
# Copies src to dest with __PLACEHOLDER__ substitution. Honors --force / --dry-run.
render() {
    local src="$1" dest="$2"
    if [[ -e "$dest" && $FORCE -eq 0 ]]; then
        log "skip (exists): ${dest#$TARGET/}"
        return 0
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        log "would write: ${dest#$TARGET/}"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    sed \
        -e "s|__DEVELOPER__|${DEVELOPER}|g" \
        -e "s|__PROJECT__|${NAME}|g" \
        -e "s|__VERSION__|${VERSION}|g" \
        -e "s|__PORT__|${PORT}|g" \
        -e "s|__LONGPOLL_PORT__|${LONGPOLL_PORT}|g" \
        -e "s|__DEBUG_PORT__|${DEBUG_PORT}|g" \
        -e "s|__DB_HOST__|${DB_HOST}|g" \
        -e "s|__DB_USER__|${DB_USER}|g" \
        -e "s|__DB_PASSWORD__|${DB_PASSWORD}|g" \
        "$src" > "$dest"
    log "wrote: ${dest#$TARGET/}"
}

# Plain copy (no templating).
copy() {
    local src="$1" dest="$2"
    if [[ -e "$dest" && $FORCE -eq 0 ]]; then
        log "skip (exists): ${dest#$TARGET/}"
        return 0
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        log "would copy: ${dest#$TARGET/}"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    cp "$src" "$dest"
    log "copied: ${dest#$TARGET/}"
}

# --- Banner -----------------------------------------------------------------
say "odoo_dev_env bootstrap"
log "target:     $TARGET"
log "project:    $NAME"
log "developer:  $DEVELOPER"
log "version:    Odoo $VERSION.0"
log "ports:      web=$PORT longpoll=$LONGPOLL_PORT debug=$DEBUG_PORT"
log "db mode:    $DB_MODE ($DB_HOST as $DB_USER)"
[[ $ENTERPRISE -eq 1 ]] && log "enterprise: mount ./enterprise"
[[ $FORCE     -eq 1 ]] && log "force:      ON (will overwrite)"
[[ $DRY_RUN   -eq 1 ]] && log "dry-run:    no files will be written"
echo

# --- Render ------------------------------------------------------------------
render "$TEMPLATES_DIR/Dockerfile"          "$TARGET/Dockerfile"
if [[ "$DB_MODE" == "compose" ]]; then
    render "$TEMPLATES_DIR/docker-compose.compose.yml" "$TARGET/docker-compose.yml"
else
    render "$TEMPLATES_DIR/docker-compose.yml"         "$TARGET/docker-compose.yml"
fi
render "$TEMPLATES_DIR/entrypoint.sh"       "$TARGET/entrypoint.sh"
render "$TEMPLATES_DIR/wait-for-psql.py"    "$TARGET/wait-for-psql.py"
render "$TEMPLATES_DIR/conf/odoo.conf"      "$TARGET/conf/odoo.conf"
render "$TEMPLATES_DIR/requirements.txt"    "$TARGET/requirements.txt"
render "$TEMPLATES_DIR/.env.example"        "$TARGET/.env.example"
render "$TEMPLATES_DIR/.env.example"        "$TARGET/.env"
render "$TEMPLATES_DIR/.vscode/launch.json" "$TARGET/.vscode/launch.json"

# Permissions for executable files.
if [[ $DRY_RUN -eq 0 ]]; then
    chmod +x "$TARGET/entrypoint.sh" "$TARGET/wait-for-psql.py" 2>/dev/null || true
fi

# --- DB mode tweaks ---------------------------------------------------------
# In compose mode, the odoo container talks to a sibling service named `db`,
# so the .env override is required.
if [[ "$DB_MODE" == "compose" && $DRY_RUN -eq 0 ]]; then
    sed -i 's|^DB_PORT_5432_TCP_ADDR=.*|DB_PORT_5432_TCP_ADDR=db|' "$TARGET/.env"
    log "set DB_PORT_5432_TCP_ADDR=db in .env (compose mode)"
fi

# --- Enterprise mount -------------------------------------------------------
if [[ $ENTERPRISE -eq 1 && $DRY_RUN -eq 0 ]]; then
    say "adding ./enterprise mount to docker-compose.yml"
    if ! grep -q "/mnt/extra-addons-enterprise" "$TARGET/docker-compose.yml"; then
        sed -i 's|- ./:/mnt/extra-addons:delegated|- ./:/mnt/extra-addons:delegated\n      - ./enterprise/:/mnt/extra-addons-enterprise:delegated|' "$TARGET/docker-compose.yml"
        # Add to addons_path so Odoo finds it.
        sed -i 's|^addons_path = .*|addons_path = /mnt/extra-addons,/mnt/extra-addons-enterprise|' "$TARGET/conf/odoo.conf"
    fi
fi

# --- .gitignore augmentation ------------------------------------------------
if [[ $DRY_RUN -eq 0 ]]; then
    SNIPPET="$TEMPLATES_DIR/gitignore.snippet"
    GITIGNORE="$TARGET/.gitignore"
    if [[ ! -f "$GITIGNORE" ]]; then
        cp "$SNIPPET" "$GITIGNORE"
        log "wrote: .gitignore"
    elif ! grep -q "odoo_dev_env" "$GITIGNORE"; then
        printf "\n" >> "$GITIGNORE"
        cat "$SNIPPET" >> "$GITIGNORE"
        log "appended to: .gitignore"
    else
        log "skip (already augmented): .gitignore"
    fi
fi

# --- Final tips -------------------------------------------------------------
echo
say "done. Next:"
log "1) Review .env (DB host, password)"
log "2) docker compose up --build"
log "3) Open http://localhost:$PORT — admin password from conf/odoo.conf"
log "4) F5 in VS Code to attach the debugger on port $DEBUG_PORT"
