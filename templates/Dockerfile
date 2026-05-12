ARG ODOO_VERSION=19.0
FROM odoo:${ODOO_VERSION}

# Run apt/install as root, drop back to odoo at the end.
USER root

# --- Extra python deps -------------------------------------------------------
# Put any project-specific Python packages in requirements.txt next to this file.
# debugpy is required for the remote debugging port exposed by entrypoint.sh.
COPY ./requirements.txt /tmp/requirements.txt
RUN pip3 install -r /tmp/requirements.txt --break-system-packages --ignore-installed

# --- Custom entrypoint -------------------------------------------------------
# Wraps the default Odoo entrypoint with `debugpy --listen 0.0.0.0:3001` so
# VS Code can attach. See .vscode/launch.json on the host side.
COPY ./entrypoint.sh /usr/bin/odoo_dev_entrypoint.sh
COPY ./wait-for-psql.py /usr/local/bin/wait-for-psql.py
RUN chmod +x /usr/bin/odoo_dev_entrypoint.sh /usr/local/bin/wait-for-psql.py

# Ensure filestore dirs exist and are writable by the unprivileged odoo user.
RUN mkdir -p /var/lib/odoo/sessions && chown -R odoo:odoo /var/lib/odoo

USER odoo

ENTRYPOINT ["/usr/bin/odoo_dev_entrypoint.sh"]
CMD ["odoo"]
