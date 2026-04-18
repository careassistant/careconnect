# ADR 0010 — Kamal for Containerized Deployment

## Status

Accepted

## Context

The application needs a deployment strategy that supports:
- Zero-downtime deploys to AWS EC2 instances.
- Docker-based builds for reproducible, environment-agnostic deployments.
- Private container registry (AWS ECR) for image distribution.
- Semantic versioning of releases.
- A manageable operational complexity for a small team.

Kubernetes was considered but is over-engineered for the current scale. Heroku/Render
add recurring platform costs. Capistrano is Ruby-specific and not container-native.

## Decision

Use **Kamal** (the Rails-native Docker deployment tool) with **AWS ECR** as the
container registry and **AWS EC2** as the target infrastructure.

The Docker build is split across multiple images to optimize layer caching and
build time:

| Image               | Purpose                                     |
|---------------------|---------------------------------------------|
| `Dockerfile.base`   | Ruby + system dependencies                  |
| `Dockerfile.libpostal` | libpostal address parsing library        |
| `Dockerfile.libtorch` | libtorch 2.6 for the Informers ONNX model|
| `Dockerfile`        | Final app image (builds on above layers)    |
| `cached-model`      | Pre-downloaded Informers ONNX model files   |

Deployment is scripted via `bin/deploy.sh`:

```sh
bin/deploy.sh              # Deploy latest tag
bin/deploy.sh tag message  # Create a new semantic version tag and deploy
```

Kamal manages accessory services (Redis) alongside the app container and streams
logs via `kamal app logs -r web -f`.

AWS infrastructure is defined via CloudFormation templates:
- VPC with public/private subnets across two AZs.
- NAT Gateway in the A-zone (app servers).
- SSH bastion host for secure access to private instances.
- EC2 `c8g.large` (ARM Graviton) as the application server.
- AWS CloudWatch for Docker log aggregation.

## Consequences

**Positive**
- Kamal handles zero-downtime deploys (rolling replacement) with minimal
  configuration.
- Multi-stage Docker images keep the final image lean while supporting complex native
  dependencies (libtorch, libpostal).
- Semantic version tags via `bin/deploy.sh` give a clear release history in ECR.
- ARM-based `c8g.large` instance offers better price/performance than x86 equivalents.

**Negative / Trade-offs**
- Building and pushing multiple Docker images to ECR before each deploy adds to
  deploy time. The `cached-model` image must be rebuilt manually when the embedding
  model changes.
- The bastion host must be started before SSH access to private instances
  (`bin/careconnect-bastion.sh up`) and stopped afterward to reduce cost.
- `cfn-hup` service was found to cause instance downtime and has been disabled
  manually — this is a known operational debt.
- Assets are precompiled in the container but currently served from the instance;
  CDN offloading via S3 is a noted TODO.
