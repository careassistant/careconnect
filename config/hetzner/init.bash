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

# ── 7. DOCKER ───────────────────────────────────────────────────
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
  sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
  https://download.docker.com/linux/ubuntu resolute stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker $USER

# ── 8. CREATE DATABASE & ENABLE EXTENSIONS ──────────────────────
# sudo -u postgres createdb care_connect
sudo -u postgres psql -c "CREATE EXTENSION IF NOT EXISTS vector;"
sudo -u postgres psql -c "CREATE EXTENSION IF NOT EXISTS pg_trgm;"
sudo -u postgres psql -c "CREATE DATABASE care_connect;"

# NOTE: export PGPASSWORD='password here'
sudo -u postgres psql <<SQL
CREATE USER careapp WITH PASSWORD '$PGPASSWORD' CREATEDB;
GRANT ALL PRIVILEGES ON DATABASE care_connect TO careapp;
SQL

# Create user
useradd -m -s /bin/bash deploy

# Add to docker group
usermod -aG docker deploy

# Add to sudo group (optional, if you want sudo access)
usermod -aG sudo deploy

# Copy root's authorized_keys so you can SSH in as deploy
mkdir -p /home/deploy/.ssh
cp /root/.ssh/authorized_keys /home/deploy/.ssh/
chown -R deploy:deploy /home/deploy/.ssh
chmod 700 /home/deploy/.ssh
chmod 600 /home/deploy/.ssh/authorized_keys

# kamal deployment
echo '127.0.0.1 host.lima.internal' >> /etc/hosts

# create swam because libpostal build
fallocate -l 8G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' | tee -a /etc/fstab

echo "✓ All done. Run: newgrp docker (to use Docker without sudo)"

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
