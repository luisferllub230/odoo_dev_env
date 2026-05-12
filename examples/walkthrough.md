# Walkthrough: bootstrap a new project

End-to-end, ~3 minutes.

```bash
# 1. Make a new project folder with one custom module.
mkdir -p ~/repos/my_module && cd ~/repos/my_module
git init
mkdir my_module && touch my_module/__init__.py
cat > my_module/__manifest__.py <<'PY'
{"name": "my_module", "version": "19.0.1.0.0", "depends": ["base"]}
PY

# 2. Bootstrap.
~/repos/odoo_dev_env/bootstrap.sh --version 19

# 3. Up.
docker compose up --build
```

Visit <http://localhost:8019>. Create database `dev_my_module`. Install
**my_module** from Apps. Edit `__manifest__.py` or any Python file, then
`docker compose restart odoo` (or pass `--dev=reload`).

Attach the VS Code debugger (F5). Drop a breakpoint in your model. Trigger.
Done.
