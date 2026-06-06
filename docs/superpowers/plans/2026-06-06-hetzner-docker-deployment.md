# Hetzner Docker Deployment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace AWS ECR deployment with a self-contained amd64 Docker image deployed to Hetzner (`5.223.94.89`) via Kamal with a local registry accessory — no external registry required.

**Architecture:** Multi-stage `Dockerfile` (libpostal-build → build → final) for linux/amd64. libpostal compiled in an isolated stage. libtorch downloaded as a prebuilt CPU zip (no compilation). Kamal runs a local Docker registry accessory on the Hetzner server, pushed to via SSH tunnel at `localhost:5000`. PostgreSQL and Redis run on the host; app container reaches them via `host.docker.internal`.

**Tech Stack:** Ruby 3.3.7, Rails, Kamal 2.x, Docker Buildx, libpostal (compiled from source), libtorch 2.6.0 CPU (prebuilt)

---

## File Map

| File | Action | Responsibility |
|------|--------|----------------|
| `Dockerfile` | Full rewrite | amd64 multi-stage build: libpostal-build, build, final |
| `config/deploy.yml` | Modify | Hetzner server, local registry, amd64 arch, host networking, models volume |
| `.kamal/secrets` | Modify | Remove AWS ECR password, add DATABASE_URL |

---

### Task 1: Rewrite Dockerfile for amd64 multi-stage build

**Files:**
- Modify: `Dockerfile`

- [ ] **Step 1: Replace the entire Dockerfile**

```dockerfile
# syntax=docker/dockerfile:1
# check=error=true

# ── Stage 1: Compile libpostal ───────────────────────────────────
FROM ruby:3.3.7-slim AS libpostal-build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      git cmake build-essential pkg-config \
      autoconf automake libtool libomp-dev && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

RUN git clone https://github.com/openvenues/libpostal /opt/libpostal && \
    cd /opt/libpostal && \
    ./bootstrap.sh && \
    ./configure --datadir=/usr/share/libpostal && \
    make -j$(nproc) && \
    make install && \
    ldconfig

# ── Stage 2: Build app ───────────────────────────────────────────
FROM ruby:3.3.7-slim AS build

COPY --from=libpostal-build /usr/local /usr/local
COPY --from=libpostal-build /usr/share/libpostal /usr/share/libpostal

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential git curl unzip \
      pkg-config autoconf automake libtool \
      libyaml-dev libpq-dev libopenblas-dev && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    ldconfig

# Download prebuilt libtorch CPU for amd64 (~1 GB, cached after first build)
RUN curl -fsSL \
      "https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip" \
      -o /tmp/libtorch.zip && \
    unzip -q /tmp/libtorch.zip -d /opt && \
    rm /tmp/libtorch.zip

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development"

RUN bundle config build.torch-rb --with-torch-dir=/opt/libtorch

WORKDIR /careconnect

COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3
RUN bundle exec bootsnap precompile --gemfile

COPY . .
RUN bundle exec bootsnap precompile app/ lib/

RUN rm -rf \
    ~/.bundle/ \
    "${BUNDLE_PATH}"/ruby/*/cache \
    "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

# ── Stage 3: Runtime ─────────────────────────────────────────────
FROM ruby:3.3.7-slim

COPY --from=libpostal-build /usr/local /usr/local
COPY --from=libpostal-build /usr/share/libpostal /usr/share/libpostal
COPY --from=build /opt/libtorch /opt/libtorch

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      curl libjemalloc2 libvips \
      libpq5 libopenblas-dev && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    ldconfig

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development" \
    XDG_CACHE_HOME=/careconnect/models

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /careconnect /careconnect

WORKDIR /careconnect

RUN groupadd --system --gid 1000 careconnect && \
    useradd careconnect --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R careconnect:careconnect db log storage tmp app/javascript

USER 1000:1000

ENTRYPOINT ["/careconnect/bin/docker-entrypoint"]
EXPOSE 80
CMD ["./bin/rails", "server", "-p", "80"]
```

- [ ] **Step 2: Commit**

```bash
git add Dockerfile
git commit -m "🐳 Rewrite Dockerfile for amd64 self-contained multi-stage build"
```

---

### Task 2: Update config/deploy.yml for Hetzner

**Files:**
- Modify: `config/deploy.yml`

- [ ] **Step 1: Update builder arch from arm64 to amd64**

Find:
```yaml
builder:
  context: . # NOTE: will always use the checked out local version
  arch: arm64
  secrets:
    - RAILS_MASTER_KEY
```

Replace with:
```yaml
builder:
  context: . # NOTE: will always use the checked out local version
  arch: amd64
  secrets:
    - RAILS_MASTER_KEY
```

- [ ] **Step 2: Update registry to local**

Find:
```yaml
registry:
  server: 342459433666.dkr.ecr.us-west-2.amazonaws.com
  username: AWS
  password: <%= %x(aws ecr get-login-password) %>
```

Replace with:
```yaml
registry:
  server: localhost:5000
  username: ""
  password: ""
```

- [ ] **Step 3: Update server host and remove AWS logging**

Find:
```yaml
servers:
  web:
    hosts:
      - careapp-apr25
    options:
      <<: *web-healthcheck
      cpus: 2
    logging:
      driver: awslogs
      options:
        awslogs-region: us-west-2
        awslogs-group: careapp-apr25-Logs-6bcFXbFfaQ8o
        awslogs-stream: i-0f395d031f0cdd850/careapp-apr25/web
    labels:
      careapp: web
```

Replace with:
```yaml
servers:
  web:
    hosts:
      - 5.223.94.89
    options:
      <<: *web-healthcheck
      cpus: 2
      add-host: "host.docker.internal:host-gateway"
    labels:
      careapp: web
```

- [ ] **Step 4: Remove top-level AWS logging block**

Find and delete this entire block:
```yaml
logging:
  driver: awslogs
  options:
    awslogs-region: us-west-2
    awslogs-group: careapp-apr25-Logs-6bcFXbFfaQ8o
    awslogs-stream: i-0f395d031f0cdd850/careapp-apr25
```

- [ ] **Step 5: Update SSH user**

Find:
```yaml
ssh:
  user: ec2-user
```

Replace with:
```yaml
ssh:
  user: root
```

- [ ] **Step 6: Add DATABASE_URL secret and REDIS_URL env var**

Find:
```yaml
env:
  secret:
    - RAILS_MASTER_KEY
    - RELEASE_VERSION
  clear:
```

Replace with:
```yaml
env:
  secret:
    - RAILS_MASTER_KEY
    - RELEASE_VERSION
    - DATABASE_URL
  clear:
    REDIS_URL: redis://host.docker.internal:6379/1
```

- [ ] **Step 7: Add models volume**

Find:
```yaml
# # Use a persistent storage volume for sqlite database files and local Active Storage files.
# # Recommended to change this to a mounted volume path that is backed up off server.
# volumes:
#   - "care_connect_storage:/rails/storage"
```

Replace with:
```yaml
# Persists the sentence-transformer model across deploys (downloaded on first request)
volumes:
  - "/careconnect/models:/careconnect/models"
```

- [ ] **Step 8: Replace accessories — remove redis, add registry, keep mailpit**

Find the entire `accessories:` block:
```yaml
accessories:
  redis:
    image: redis:7.0
    # host: careapp-apr25
    # port: "127.0.0.1:6379:6379"
    roles:
      - web
      # - job
    directories:
      - data:/data
    options:
      restart: always
      cpus: 1
  mailpit:
    image: axllent/mailpit
    roles:
      - web
      # - job
    options:
      restart: always
      cpus: 1
    env:
      clear:
        MP_UI_AUTH: "zYSglBfHzzxKEMcB:eMnSekF3l7fJJEKuybyILIB6X5ps51oA"
```

Replace with:
```yaml
accessories:
  registry:
    image: registry:2
    host: 5.223.94.89
    port: "127.0.0.1:5000:5000"
    options:
      restart: always
  mailpit:
    image: axllent/mailpit
    roles:
      - web
    options:
      restart: always
      cpus: 1
    env:
      clear:
        MP_UI_AUTH: "zYSglBfHzzxKEMcB:eMnSekF3l7fJJEKuybyILIB6X5ps51oA"
```

> Note: Redis is removed — it runs on the host. The registry accessory binds to `127.0.0.1:5000` on the server (not exposed publicly).

- [ ] **Step 9: Commit**

```bash
git add config/deploy.yml
git commit -m "🔧 Update Kamal deploy config for Hetzner with local registry"
```

---

### Task 3: Update .kamal/secrets

**Files:**
- Modify: `.kamal/secrets`

- [ ] **Step 1: Remove ECR password line, add DATABASE_URL**

Find:
```bash
# Grab the registry password from ENV
KAMAL_REGISTRY_PASSWORD=$KAMAL_REGISTRY_PASSWORD

# Improve security by using a password manager. Never check config/master.key into git!
RAILS_MASTER_KEY=$(cat config/credentials/production.key)

RELEASE_VERSION=$RELEASE_VERSION
```

Replace with:
```bash
# Local registry needs no password
# Improve security by using a password manager. Never check config/master.key into git!
RAILS_MASTER_KEY=$(cat config/credentials/production.key)

DATABASE_URL=$DATABASE_URL

RELEASE_VERSION=$RELEASE_VERSION
```

- [ ] **Step 2: Commit**

```bash
git add .kamal/secrets
git commit -m "🔑 Remove AWS ECR registry secret, add DATABASE_URL"
```

---

### Task 4: Bootstrap registry and deploy

**Prerequisites:**
- Docker is installed on `5.223.94.89` (verify: `ssh root@5.223.94.89 docker ps`)
- PostgreSQL `care_connect` database exists on the server with a password-authenticated user

- [ ] **Step 1: Set postgres password on Hetzner (if not set)**

```bash
ssh root@5.223.94.89 "sudo -u postgres psql -c \"ALTER USER postgres PASSWORD 'CHOOSE_A_PASSWORD';\""
```

- [ ] **Step 2: Export required env vars locally before running Kamal**

```bash
export DATABASE_URL="postgres://postgres:CHOOSE_A_PASSWORD@host.docker.internal:5432/care_connect"
export RELEASE_VERSION="hetzner-v1"
```

- [ ] **Step 3: Boot the local registry accessory on the server**

```bash
kamal accessory boot registry
```

Expected output ends with: `Finished all in X seconds`

Verify it's running:
```bash
ssh root@5.223.94.89 "docker ps | grep registry"
```

Expected: a container named `care_connect-registry` listening on `127.0.0.1:5000`.

- [ ] **Step 4: Run first deploy**

```bash
kamal setup
```

This will:
1. Build the amd64 image locally (~15 min first time — libpostal compile + libtorch download)
2. Push via SSH tunnel to `localhost:5000` on the server
3. Pull and start the container on `5.223.94.89`

Expected final line: `Finished all in X seconds`

- [ ] **Step 5: Verify app is healthy**

```bash
kamal app logs
```

Expected: Rails boot log with no errors. Look specifically for:
- No `DATABASE_URL` missing errors
- No `REDIS_URL` missing errors
- `Listening on http://0.0.0.0:80`

```bash
curl -I http://5.223.94.89/up
```

Expected: `HTTP/1.1 200 OK`

- [ ] **Step 6: Trigger model download (first request)**

The `informers` sentence-transformer model downloads on first use. Make one request that triggers an embedding:

```bash
curl -s http://5.223.94.89/up  # basic health — no model needed
```

The model will download automatically when the first embedding is needed in normal app usage. It persists to `/careconnect/models` via the Docker volume.
