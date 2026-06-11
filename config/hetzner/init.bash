#!/bin/bash -e
# ssh root@5.223.94.89

# ── 1. SYSTEM UPDATE ────────────────────────────────────────────
sudo apt update && sudo apt upgrade -y
sudo apt install -y build-essential git curl gnupg lsb-release ca-certificates

# ── 2. POSTGRESQL ───────────────────────────────────────────────
sudo apt install -y postgresql postgresql-contrib postgresql-server-dev-all

# ── 3. PG_VECTOR (build from source — PG18 requires main branch) ─
cd /tmp
git clone https://github.com/pgvector/pgvector.git
cd pgvector && make && sudo make install
cd /tmp && rm -rf pgvector

# ── 4. PG_TRGM (included in postgresql-contrib, just enable it) ──
# (enabled per-database later)

# ── 5. PG_SEARCH (ParadeDB, noble build works on resolute) ───────
curl -L "https://github.com/paradedb/paradedb/releases/download/v0.23.5/postgresql-18-pg-search_0.23.5-1PARADEDB-noble_amd64.deb" \
  -o /tmp/pg_search.deb
sudo apt-get install -y /tmp/pg_search.deb
rm /tmp/pg_search.deb

# Add pg_search to preload and restart postgres
sudo -u postgres psql -c "ALTER SYSTEM SET shared_preload_libraries = 'pg_search';"
sudo systemctl restart postgresql

# ── 6. REDIS ────────────────────────────────────────────────────
sudo apt install -y redis-server
sudo systemctl enable redis-server
sudo systemctl start redis-server

# ── 7. NGINX ────────────────────────────────────────────────────
sudo apt install -y nginx

# Route nginx error log to stderr so journald captures it via the service unit.
sudo sed -i 's|error_log .*/error\.log.*|error_log /dev/stderr;|' /etc/nginx/nginx.conf

# ── 8. CREATE DATABASE, USER & ENABLE EXTENSIONS ─────────────────
sudo -u postgres psql -c "CREATE DATABASE care_connect;"

# NOTE: export PGPASSWORD='password here'
sudo -u postgres psql <<SQL
CREATE USER careapp WITH PASSWORD '$PGPASSWORD' CREATEDB;
GRANT ALL PRIVILEGES ON DATABASE care_connect TO careapp;
\c care_connect
-- Grant on all existing schemas (covers public + any pre-created schemas)
DO \$\$
DECLARE s text;
BEGIN
  FOR s IN SELECT nspname FROM pg_namespace
           WHERE nspname NOT LIKE 'pg_%' AND nspname <> 'information_schema'
  LOOP
    EXECUTE 'GRANT ALL ON SCHEMA ' || quote_ident(s) || ' TO careapp';
    EXECUTE 'GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA ' || quote_ident(s) || ' TO careapp';
    EXECUTE 'GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA ' || quote_ident(s) || ' TO careapp';
  END LOOP;
END \$\$;
-- Future schemas/tables/sequences created by postgres are also accessible
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT ALL ON SCHEMAS TO careapp;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT ALL ON TABLES TO careapp;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT ALL ON SEQUENCES TO careapp;
SQL

# Create extensions inside care_connect as postgres (superuser required).
# Migrations use IF NOT EXISTS so they're no-ops when already present.
sudo -u postgres psql -d care_connect -c "CREATE SCHEMA IF NOT EXISTS shared_extensions;"
sudo -u postgres psql -d care_connect -c "CREATE EXTENSION IF NOT EXISTS vector SCHEMA shared_extensions;"
sudo -u postgres psql -d care_connect -c "CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA shared_extensions;"
sudo -u postgres psql -d care_connect -c "CREATE EXTENSION IF NOT EXISTS pg_search SCHEMA shared_extensions;"
sudo -u postgres psql -d care_connect -c "CREATE EXTENSION IF NOT EXISTS hstore SCHEMA shared_extensions;"
sudo -u postgres psql -d care_connect -c "CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\" SCHEMA shared_extensions;"

# Create user
useradd -m -s /bin/bash deploy

# Add to sudo group
usermod -aG sudo deploy

# Grant passwordless sudo for initial setup.
# bin/deploy-init step 8 replaces this with the restricted systemctl-only entry.
echo 'deploy ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/careconnect
chmod 440 /etc/sudoers.d/careconnect

# Copy root's authorized_keys so you can SSH in as deploy
mkdir -p /home/deploy/.ssh
cp /root/.ssh/authorized_keys /home/deploy/.ssh/
chown -R deploy:deploy /home/deploy/.ssh
chmod 700 /home/deploy/.ssh
chmod 600 /home/deploy/.ssh/authorized_keys

# Allow nginx (www-data) to traverse the deploy home directory to serve
# static assets. Execute-only: www-data can enter directories but not list them.
# The deeper paths (careconnect/, current/, public/) are pre-created here so
# the chmod takes effect now; Capistrano will populate them on first deploy.
chmod o+x /home/deploy
mkdir -p /home/deploy/careconnect/current/public
chmod o+x /home/deploy/careconnect
chmod o+x /home/deploy/careconnect/current
chmod o+x /home/deploy/careconnect/current/public
chown -R deploy:www-data /home/deploy/careconnect
chmod -R 755 /home/deploy/careconnect/current/public

# ── 9. NODE.JS + PNPM ───────────────────────────────────────────
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y nodejs
su - deploy -c 'curl -fsSL https://get.pnpm.io/install.sh | sh -'

# ── 11. SWAP (required for libpostal compile) ────────────────────
fallocate -l 8G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' | tee -a /etc/fstab

# ── 12. LIBTORCH (CPU, ~1 GB) ────────────────────────────────────
curl -fsSL \
  "https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip" \
  -o /tmp/libtorch.zip
apt-get install -y unzip
unzip -q /tmp/libtorch.zip -d /opt
rm /tmp/libtorch.zip

# ── 13. LIBPOSTAL ────────────────────────────────────────────────
apt-get install -y cmake pkg-config autoconf automake libtool libomp-dev
git clone --depth=1 https://github.com/openvenues/libpostal /opt/libpostal
cd /opt/libpostal
./bootstrap.sh
./configure --datadir=/usr/share/libpostal --disable-sse2
make -j1
make install
ldconfig
cd /tmp && rm -rf /opt/libpostal

echo "✓ All done. Continue with DEPLOYMENT.md first-time server setup steps."

# # -----------------------------------------------------------------
# # UNINSTALL Script
# # -----------------------------------------------------------------
#
# ```bash
# # ── 1. PG EXTENSIONS ────────────────────────────────────────────
# sudo -u postgres psql -c "DROP EXTENSION IF EXISTS pg_search;"
# sudo -u postgres psql -c "DROP EXTENSION IF EXISTS pg_trgm;"
# sudo -u postgres psql -c "DROP EXTENSION IF EXISTS vector;"
#
# # Reset shared_preload_libraries
# sudo -u postgres psql -c "ALTER SYSTEM RESET shared_preload_libraries;"
# sudo systemctl restart postgresql
#
# # ── 2. PG_SEARCH ────────────────────────────────────────────────
# sudo apt-get remove -y --purge postgresql-18-pg-search
#
# # ── 3. PG_VECTOR (was built from source) ────────────────────────
# cd /tmp
# git clone https://github.com/pgvector/pgvector.git
# cd pgvector && sudo make uninstall
# cd /tmp && rm -rf pgvector
#
# # ── 4. POSTGRESQL ───────────────────────────────────────────────
# sudo apt-get remove -y --purge postgresql postgresql-contrib postgresql-server-dev-all postgresql-18
# sudo rm -rf /etc/postgresql /var/lib/postgresql /var/log/postgresql
#
# # ── 5. REDIS ────────────────────────────────────────────────────
# sudo systemctl stop redis-server
# sudo apt-get remove -y --purge redis-server
# sudo rm -rf /var/lib/redis /etc/redis
#
# # ── 6. DOCKER ───────────────────────────────────────────────────
# sudo systemctl stop docker
# sudo apt-get remove -y --purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
# sudo rm -rf /var/lib/docker /var/lib/containerd /etc/docker
# sudo rm -f /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.gpg
#
# # ── 7. CLEANUP ──────────────────────────────────────────────────
# sudo apt-get autoremove -y
# sudo apt update
# ```
