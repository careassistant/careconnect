# Hetzner Docker Deployment Design

**Date:** 2026-06-06
**Status:** Approved

## Goal

Replace AWS ECR-based deployment with a self-contained amd64 Docker image deployed to a Hetzner VPS (`5.223.94.89`) using Kamal with a local registry accessory. No external image registry required.

---

## Context

The current `Dockerfile` is tightly coupled to AWS ECR:
- Pulls 4 pre-built images from ECR: `base`, `libpostal`, `libtorch`, `cached-model`
- Built for `arm64v8` (Apple Silicon / AWS Graviton)
- Requires AWS credentials on the deploy machine and the server

The Hetzner server (`cpx32`) is **amd64**, which changes the build economics significantly:
- `libtorch`: official prebuilt CPU binaries available from `pytorch.org` — no compilation needed
- `libpostal`: compiles fast on native amd64 (~5 min vs cross-compile pain on arm64)
- Result: a single self-contained `Dockerfile` can replace all 4 ECR images

---

## Architecture

### Multi-stage Dockerfile (amd64)

```
Stage: libpostal-build
  FROM ruby:3.3.7-slim
  - Install: git cmake build-essential pkg-config autoconf automake libtool
  - Clone + compile libpostal from source
  - Output: /usr/local/*, /usr/share/libpostal

Stage: build
  FROM ruby:3.3.7-slim
  - COPY --from=libpostal-build (binaries + data)
  - Download prebuilt libtorch CPU zip from download.pytorch.org → /opt/libtorch
  - Install build deps: libpq-dev libyaml-dev build-essential
  - bundle config build.torch-rb --with-torch-dir=/opt/libtorch
  - bundle install --local
  - bootsnap precompile
  - Copy app code

Stage: final (runtime)
  FROM ruby:3.3.7-slim
  - COPY --from=libpostal-build (binaries + data)
  - COPY --from=build /opt/libtorch, gems, app code
  - Install runtime deps only: libpq5 libjemalloc2 libvips libopenblas-dev
  - ENV XDG_CACHE_HOME=/careconnect/models
  - Non-root user (careconnect uid/gid 1000)
  - EXPOSE 80
  - ENTRYPOINT bin/docker-entrypoint
  - CMD rails server -p 80
```

### Model caching

The `informers` gem downloads the sentence-transformer model into `XDG_CACHE_HOME` (`/careconnect/models`) on first use. This directory is mounted as a **Docker volume** so it persists across deploys and is not baked into the image.

---

## Deploy Flow

```
Developer machine
  │
  ├── kamal deploy
  │     └── docker buildx build --platform linux/amd64
  │           (first build: ~15 min; subsequent: layer-cached)
  │
  ├── push → localhost:5000
  │     (SSH tunnel to Hetzner server; registry running as Kamal accessory)
  │
  └── Kamal SSHes into 5.223.94.89
        └── docker pull localhost:5000/care_connect + rolling restart
              ├── PostgreSQL on host
              ├── Redis on host
              └── App container (port 80)
```

---

## Changes Required

### `Dockerfile` — full rewrite
- Drop `ARG ECR_URI` and all `FROM $ECR_URI/...` references
- Drop all `COPY --from=342459433666.dkr.ecr...` lines
- Add `libpostal-build` stage
- Replace libtorch ECR copy with `curl` download of prebuilt zip
- Change `FROM arm64v8/ruby:3.3.7-slim` → `FROM ruby:3.3.7-slim`
- Add models volume mount point

### `config/deploy.yml` (Kamal)
- `registry.server`: `localhost:5000` (Kamal opens an SSH tunnel so the local push lands on the server's registry)
- `registry.username` / `registry.password`: empty strings (local registry requires no auth)
- Add `accessories.registry` for the local registry container
- Update `servers` to point to `5.223.94.89`
- Add `volumes` entry for `/careconnect/models`

### `Dockerfile.base`, `Dockerfile.libpostal`, `Dockerfile.libtorch`
- No changes — kept as arm64/AWS reference

---

## Constraints

- libtorch prebuilt URL: `https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip`
- Ruby version must stay `3.3.7` (matches `.ruby-version`)
- PostgreSQL and Redis run on the host, not in containers
- `bin/docker-entrypoint` and `bin/deploy.sh` unchanged
