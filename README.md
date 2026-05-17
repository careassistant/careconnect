# care_connect

This is a Rails 8.0 app.

## Prerequisites

This project requires:

- Ruby (see [.ruby-version](./.ruby-version)), preferably managed using [rbenv](https://github.com/rbenv/rbenv)
- Node 20 (LTS) or newer
- Yarn 1.x (classic)
- PostgreSQL must be installed and accepting connections

On macOS, these [Homebrew](http://brew.sh) packages are recommended:

```sh
brew install rbenv
brew install node
brew install yarn
brew install postgresql@17
brew install pgvector
brew install pytorch
```

### install specific libtorch version 2.6

#### macos x
```sh
cd vendor
curl -L https://download.pytorch.org/libtorch/cpu/libtorch-macos-arm64-2.6.0.zip > libtorch.zip
unzip -q libtorch.zip
```

#### linux

```sh
cd vendor
curl -L https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip > libtorch-docker.zip
unzip -q libtorch-docker.zip
```

```sh
bundle config build.torch-rb --with-torch-dir=$(pwd)/vendor/libtorch
```

### ollama

```sh
ollama pull llama3.2
ollama serve
```

## Getting started

### bin/setup

Run this script to install necessary dependencies and prepare the Rails app to be started for the first time.

```sh
bin/setup
```

> [!TIP]
> The `bin/setup` script is idempotent and is designed to be run often. You should run it every time you pull code that introduces new dependencies or makes other significant changes to the project.

### Run the app!

Start the Rails server with this command:

```sh
bin/dev
```

> run assets only [Procfile.assets]
```sh
bin/dev assets
```

The app will be located at <http://localhost:3000/>.

## Frontend (React + Vite)

The app has a React SPA served at `/app` alongside the traditional Rails views. It uses [Vite](https://vite.dev) via the `vite_rails` gem for bundling, with [React Router](https://reactrouter.com) for client-side navigation and [Tailwind CSS v4](https://tailwindcss.com) for styling.

### Directory layout

```
app/frontend/
├── entrypoints/
│   └── app.tsx          # Vite entry point — mounts React root
├── pages/
│   └── Home.tsx         # Landing page component
├── App.tsx              # React Router route definitions
└── index.css            # @import "tailwindcss"
```

### Rails integration

| Concern | File |
|---|---|
| SPA shell layout | `app/views/layouts/spa.html.slim` |
| Controller | `app/controllers/spa_controller.rb` |
| Routes | `GET /app` and `GET /app/*path` → `spa#index` |
| Vite config | `config/vite.json` (port 3036, source dir `app/frontend`) |

### Development

The Vite dev server is included in `bin/dev` (via `Procfile.dev`). It starts automatically alongside Rails and Tailwind:

```sh
bin/dev
```

To run Vite separately:

```sh
bin/vite dev
```

Hot module replacement (HMR) is active at `http://localhost:3036`. The Rails app proxies Vite assets automatically — no manual configuration needed.

### Adding new pages

1. Create `app/frontend/pages/MyPage.tsx`
2. Add a `<Route>` in `app/frontend/App.tsx`
3. The route is immediately available at `/app/my-page` — no Rails route changes needed

### Production build

Assets are compiled as part of `assets:precompile`:

```sh
RAILS_ENV=production bundle exec rails assets:precompile
# Vite assets are output to public/vite/
```

---

## Development

```sh
bundle exec rails db:create
bundle exec rails db:migrate
bundle exec rails db:seed
bundle exec rails ruby_llm:load_models
```

or

```sh
./bin/dbrebuild
```

Use this command to run the full suite of automated tests and lint checks:

```sh
bin/rake
```

> [!TIP]
> Rake allows you to run all checks in parallel with the `-m` option. This is much faster, but since the output is interleaved, it may be harder to read.

```sh
bin/rake -m
```

### Fixing lint issues

Some lint issues can be auto-corrected. To fix them, run:

```sh
bin/rake fix
```

> [!WARNING]
> A small number of Rubocop's auto-corrections are considered "unsafe" and may
> occasionally produce incorrect results. After running `fix`, you should
> review the changes and make sure the code still works as intended.

# Good job

```sh
bundle exec good_job start
```

# Testing

> [!TIP]
> VCR testing
> example with `vcr: { tag: :rerecord }` resets and rerecord cassettes
> remove the tag once test is satified
> source: [vcr tag rerecord](https://github.com/vcr/vcr/discussions/864#discussioncomment-3609844)

## ENV RERECORD_CASSETTES

```sh
RERECORD_CASSETTES=1 be rspec spec/ai_agents/assistant/ai/field_extractor_spec.rb spec/ai_agents/assistant/ai/intent_classifier_spec.rb spec/ai_agents/assistant/ai/planner_decomposer_spec.rb
```

## rspec bisect

```sh
OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES bundle exec rspec --bisect --seed
```

## React / Jest

```sh
npx jest
```

# Semantic Logging

https://logger.rocketjob.io/api.html

```ruby
logger.debug("Calling Supplier", request: "update", user: "Jack")
```

```ruby
SemanticLogger.tagged(user: "Jack", zip_code: 12345) do
  # All log entries in this block will include the above named tags
  logger.debug("Hello World")
end
```

# Import map

```sh
bin/importmapt pin @rails/ujs
```

# ngrok.io

```sh
ngrok http 3000
```

# Facebook Messenger

> [!NOTE]
> [Care Connect](https://www.messenger.com/t/571071729431174)

> [!NOTE]
> [Care Connect Staging](https://www.messenger.com/t/662974030223561)

## References

[Messenger Plantform Welcome Screen](https://developers.facebook.com/docs/messenger-platform/discovery/welcome-screen)

[Reference Send API](https://developers.facebook.com/docs/messenger-platform/reference/send-api/)

## Webhook Endpoints

### /webhooks/messenger/assistant

- depending on the recipient id (Facebook Page id)
  - if Facebook Page ID is Care Connect Assistant FB Page
    - meant to assist the account on their day to day operation, basically this is `Provider::OperationAgent`
  - if Facebook Page ID is Organization Facebook Page (`Contact::FacebookPage`)
    - Meant to assist the customer for scheduling

Subscription needed are:

- messages
- messaging_postbacks
- message_deliveries
- message_reads
- messaging_referrals
- message_reactions
- response_feedback

# AWS Cloudformation

https://templates.cloudonaut.io/en/

## 2 Zone VPC
https://templates.cloudonaut.io/en/stable/vpc/#vpc-with-private-and-public-subnets-in-two-availability-zones

- A zone - where app server would be hosted
- B zone - where backend end services like db/redis/elasticsearch should exists

## NAT Gateway

https://templates.cloudonaut.io/en/stable/vpc/#nat-gateway

- on A zone ( where app server would be hosted )

## Bastion

https://templates.cloudonaut.io/en/stable/vpc/#ssh-bastion-hostinstance

- on A zone

### Up/Down Bastion

```sh
bin/careconnect-bastion.sh up
```

```sh
bin/careconnect-bastion.sh down
```

```sh
ssh careconnect-bastion
ssh ec2-user@10.0.19.45
```

```sh
ssh -J careconnect-bastion ec2-user@10.0.19.45 -i ~/.ssh/app.pem
```

or

```sh
ssh careconnect-app
```
> where `careconnect-app` configured with `ProxyJump careconnect-bastion`

## EC2 care-apr25

https://templates.cloudonaut.io/en/stable/ec2/#amazon-linux-2-mutable-private

> [!IMPORTANT]
> Parameters
> Name: careapp-apr25 (suffix month-year)
>
> ParentVPCStack: vpc
>
> ParentSSHBastionStack: ssh-bastion
>
> SubnetName: A Private
>
> KeyName: app
>
> IAMUserSSHAccess: true
>
> AmazonLinux2Version: 20241014.0
>
> RestoreImageId: ami-0bcaacde1147f42f7
>
> InstanceType: c8g.large
>
> IAMUserSSHAccess: true
>
> RootVolumeSize: 124 (GiB)
>
> Log / Backup Rentention: 5

### Init App Server

```sh
sudo yum update -y
sudo yum install docker -y
sudo service docker start
sudo usermod -a -G docker ec2-user
docker run -d --name redis -p 6379:6379 --restart unless-stopped redis
```

#### rails assets precompile

```sh
RAILS_ENV=production APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile
```

TODO: upload to s3 and use cdn

# docker

```sh
brew install docker
brew install docker-buildx
```

## colima

```sh
brew install colima
```

```sh
colima start --edit
```

> [!TIP]
> Edit memory set to `8`

```sh
export AWS_PROFILE=careconnect
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin ${ECR_URI}
```

```sh
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
docker build -t ${ECR_URI}/careconnect/base -f Dockerfile.base .
docker build -t ${ECR_URI}/careconnect/libpostal -f Dockerfile.libpostal .
docker build -t ${ECR_URI}/careconnect/libtorch -f Dockerfile.libtorch .
docker build -t ${ECR_URI}/careconnect/app .
```

#### manually build care_connect-cached-model

> [!NOTE]
> considering that on Dockerfile
> `COPY --from=care_connect-cached-model /careconnect/models /careconnect/models`
> is commented out

```sh
docker run -ti care_connect bash
$ export XDG_CACHE_HOME=/careconnect/models
$ ORT_DISABLE_CPUINFO=1 APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 ./bin/rails informers:dowload_model
$ exit
```

```sh
docker commit <container_id> ${ECR_URI}/careconnect/cached-model
```

### Upload to ECR

```sh
export AWS_PROFILE=careconnect
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin ${ECR_URI}
docker tag care_connect-base ${ECR_URI}/careconnect/base
docker tag care_connect-libpostal ${ECR_URI}/careconnect/libpostal
docker tag care_connect-libtorch ${ECR_URI}/careconnect/libtorch
docker tag care_connect-cached-model ${ECR_URI}/careconnect/cached-model
docker tag care_connect ${ECR_URI}/careconnect/app
docker push ${ECR_URI}/careconnect/base
docker push ${ECR_URI}/careconnect/libpostal
docker push ${ECR_URI}/careconnect/libtorch
docker push ${ECR_URI}/careconnect/cached-model
docker push ${ECR_URI}/careconnect/app
```

## bundle package all platform

```sh
bundle package --all-platforms
```

# Kamal

> [!NOTE]
> will deploy the latest tag
> ```sh
> bin/deploy.sh
> ```

> [!NOTE]
> will create a new tag
> ```sh
> bin/deploy.sh tag message
> ```

> [!TIP]
> tail web logs
> ```sh
> kamal app logs -r web -f
> ```

# Public Activity and Audited

> [!WARNING]
> the polymorphic model uses id as integer, so model that uses `uuid`
> will not work with public `activities` and `audits`
>
> see `doc/architecture.md` for more details

# Mailpit

```sh
docker run -d --restart unless-stopped --name=mailpit -p 8025:8025 -p 1025:1025 axllent/mailpit
```

# cfn-hup Service disabled temporarily

```sh
systemctl list-units --type=service

sudo systemctl stop cfn-hup.service
sudo systemctl disable cfn-hup.service

sudo systemctl stop acpid.service
sudo systemctl stop atd.service
sudo systemctl disable acpid.service
sudo systemctl disable atd.service

sudo systemctl stop amazon-ssm-agent.service
sudo systemctl stop amazon-cloudwatch-agent.service
sudo systemctl disable amazon-ssm-agent.service
sudo systemctl disable amazon-cloudwatch-agent.service

sudo systemctl stop getty@tty1.service
sudo systemctl stop serial-getty@ttyS0.service
sudo systemctl disable getty@tty1.service
sudo systemctl disable serial-getty@ttyS0.service

```

found in the logs i-0f395d031f0cdd850/var/log/cfn-hup.log
that is believed to be the cause of server downtime
```
cfnbootstrap.packages.requests.exceptions.ConnectionError: HTTPConnectionPool(host='169.254.169.254', port=80): Max retries exceeded with url: /latest/api/token (Caused by NewConnectionError('<cfnbootstrap.packages.requests.packages.urllib3.connection.HTTPConnection object at 0xffffa6ad3370>: Failed to establish a new connection: [Errno 101] Network is unreachable'))
```

# Tailwind

Tailwind CSS is used in two places:

- **Rails views** (`.html.slim`) — managed by the `tailwindcss-rails` gem, compiled via `bin/rails tailwindcss:watch` (included in `bin/dev`)
- **React components** (`app/frontend/**`) — managed by `@tailwindcss/vite` plugin, compiled by Vite automatically

> [!NOTE]
> The `importmap-rails` gem is still present for `@rails/ujs`. React dependencies are bundled by Vite and do **not** go through importmap.

---

# LLAMA CPP

```sh
llama-server -hf ggml-org/gemma-3-1b-it-GGUF
```

## Download Qwen/Qwen2.5-14B-Instruct-GGUF q8_0

```sh
mkdir -p ~/.cache/models/qwen2.5-14b && cd ~/.cache/models/qwen2.5-14b
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00002-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00003-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00004-of-00004.gguf"
```

> with 64k context size q8_0
```sh
llama-server \
  --model ~/.cache/models/qwen2.5-14b/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf \
  --alias qwen2.5-14b \
  --port 8080 \
  --ctx-size 65536 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --threads 8
```

> with 8k context size q8_0
```sh
llama-server \
  --model ~/.cache/models/qwen2.5-14b/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf \
  --alias qwen2.5-14b \
  --port 8080 \
  --ctx-size 8192 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --threads 8 \
  --cache-type-k q8_0 \
  --cache-type-v q8_0 \
  --batch-size 4096 \
  --ubatch-size 512 \
  --jinja
```

>
```sh
hf download bartowski/Qwen2.5-14B-Instruct-GGUF \
  --include "Qwen2.5-14B-Instruct-Q4_K_M.gguf" \
  --local-dir ./qwen2.5-14b/

llama-server \
  --model ./qwen2.5-14b/Qwen2.5-14B-Instruct-Q4_K_M.gguf \
  --host 0.0.0.0 \
  --port 8080 \
  -ngl 99 \
  --flash-attn \
  --jinja \
  --ctx-size 8192
```

### LLAMA CPP vs Mistral AI

### Mistrail AI throughput

> ⏺ Mistral API (mistral-medium-2505) is a cloud API, so speed depends on their infrastructure:
>

|                            | Speed         |
|----------------------------|---------------|
| Typical throughput         | 80–150 tok/s  |
| Time to first token (TTFT) | 300–800ms    |
>
>   For your 439 output tokens:
>   - ~3–5s total vs ~17s local
>
>   Much faster than your local q8_0 (~25 tok/s), and no GPU required on your end.
>
>   The tradeoff is network latency and per-token cost — but for a care connect assistant handling customer records, the Mistral API is the practical production choice.

### Conclusion

> ⏺ For Qwen2.5-14B q8_0 (~15GB weights) the bottleneck shifts to GPU memory bandwidth + VRAM must fit the model:                                                                                       07:22:11 [58/960]
>

| GPU          | VRAM | Memory BW  | Est. tok/s | Fits model? |
|--------------|------|------------|------------|-------------|
| RTX 4000 Ada | 20GB | 192 GB/s   | 12 tok/s   | barely      |
| RTX 3090     | 24GB | 936 GB/s   | 62 tok/s   | yes         |
| RTX 4090     | 24GB | 1,008 GB/s | 67 tok/s   | yes         |
| A100 80GB    | 80GB | 2,000 GB/s | 133 tok/s  | yes         |
| H100 PCIe    | 80GB | 2,000 GB/s | 133 tok/s  | yes         |
| H100 SXM     | 80GB | 3,350 GB/s | 220 tok/s  | yes         |
>
>   To hit 80–150 tok/s → you need an A100 or H100
>
>   Cloud rental cost (RunPod/Lambda Labs):
>

| GPU       | tok/s | Hourly   | Monthly (24/7) |
|-----------|-------|----------|----------------|
| RTX 4090  | 67    | $0.50/hr | $360           |
| A100 80GB | 133   | $1.50/hr | $1,080         |
| H100      | 220   | $2.50/hr | $1,800         |
>
>   Summary:
>
>   - RTX 4090 gets you close (~67 tok/s) at reasonable cost
>   - A100/H100 hits the target but expensive
>   - Mistral API at ~$18/mo still wins by a massive margin

---

# Ruby LLM

## Seed AI model data
```ruby
bundle exec rails ruby_llm:load_models
bundle exec rails ruby_llm:update_models
```

# Postgresql pg_search

```sh
brew tap paradedb/paradedb
brew install pg_search@17
```

>  There are prebuilt .pkg installers for macOS Apple Silicon. First check your macOS
>  version:
>
>  sw_vers -productName && sw_vers -productVersion
>
>  Then download and install the matching package. For v0.21.10:
>
>  # macOS Sequoia (15.x)
>  curl -L -o pg_search.pkg "https://github.com/paradedb/paradedb/releases/download/v0.21.10/pg_search@17--0.21.10.arm64_sequoia.pkg"
>
>  Install it:
>  sudo installer -pkg pg_search.pkg -target /
>
>  Then restart PostgreSQL:
>  brew services restart postgresql@17
>
>  Verify it's now available:
>  psql -d careconnect_app_development -c "SELECT * FROM pg_available_extensions WHERE name = 'pg_search';"
>
>  Note: Double-check the exact filenames on the releases page before downloading —
>  visit https://github.com/paradedb/paradedb/releases/latest to confirm the asset
>  names match your macOS version.

## check postgresql extensions

```sh
psql -d careconnect_app_development -c "\dx"
psql -d careconnect_app_development -c "SELECT * FROM pg_available_extensions WHERE name = 'pg_search';"
```

# Claude Code — Agents & Skills

This project ships with custom Claude Code agents and skills under `.claude/`. They extend Claude's capabilities with project-specific conventions, architectural context, and automated workflows.

## Agents

Agents are autonomous sub-processes launched by Claude to handle specialized tasks. Invoke them by describing what you want — Claude routes automatically.

### `careapp-architect` — Architecture Review & Documentation

Reviews a domain folder for architectural issues, production risks, and tech debt. Produces `docs/architecture/<domain>.md`.

```
# Review mode (default) — gap analysis, production risk report, refactor plan
@careapp-architect review app/domains/commerce

# Document mode — ERD, state machines, data flow diagrams, code examples
@careapp-architect document app/ai_agents

# Standard Rails layout (domain spread across multiple dirs)
@careapp-architect review app/models/conversation app/controllers/conversations
```

### `rubocop-agent` — Ruby Style & Linting

Runs RuboCop, interprets results, applies autocorrections, and explains cop violations. Triggered automatically after Ruby file edits.

```
# Run on changed files
"Run rubocop on the files I just changed"

# Autocorrect a directory
"Fix all the linting issues in app/models/"

# Explain a specific cop
"What does Metrics/MethodLength mean and why is it firing on line 47?"
```

### `spec-overseer` — Test Writing & Review

Writes, reviews, and improves RSpec and Jest + RTL tests. Never modifies implementation files. Triggered automatically after significant code changes.

```
# Write specs for a new model
"Write specs for app/domains/commerce/models/order.rb"

# Review existing tests
"Review the tests in spec/ai_agents/calendar/chat_agent_spec.rb"

# Improve brittle/over-mocked tests
"The tests in spec/models/customer/record_spec.rb are too brittle, fix them"

# Fill coverage gaps
"Find untested paths in app/ai_agents/provider/operation_agent.rb"

# React component tests
"Write tests for app/frontend/features/Chat/Conversation/AIAvatar.jsx"
```

### `prompt-engineer` — AI Prompt Engineering

Designs and refines system prompts for the app's AI agents (`Assistant::ChatAI`, `Provider::ChatAgent`, `Customer::ChatAgent`, `Calendar::ChatAgent`). Outputs TOON-spec compliant prompts with locale-aware field names.

```
# Design a new agent prompt
"I need a prompt for an agent that handles patient intake and can look up records"

# Refine an underperforming prompt
"Our Calendar::ChatAgent keeps misunderstanding queue vs appointment requests, here's the current prompt: ..."

# Add tool-use instructions
"I'm adding a new tool to Provider::ChatAgent for searching practitioners by specialty"
```

---

## Skills

Skills are loaded as context to guide Claude's behavior for specific tasks. They are invoked via `/skill-name` or triggered automatically based on task context.

### `/careapp-architect` — Domain Architecture Skill

Loaded automatically when the `careapp-architect` agent runs. Provides review and document templates, architectural principles, and CareConnect-specific conventions for the Rails mixed-domain structure.

```
/careapp-architect review app/domains/commerce
/careapp-architect document app/ai_agents
```

### `/rspec-patterns` — RSpec Testing Patterns

Teaches CareConnect-specific RSpec conventions: real data over mocks, `factory_bot` traits for state, `change` matchers for mutations, multi-tenant awareness via `ros-apartment`. Triggered whenever writing or modifying specs.

```
# Load explicitly when writing tests
/rspec-patterns

# Triggered automatically when you say:
"Write specs for app/domains/commerce/models/order.rb"
"Add test coverage to the Calendar::ChatAgent tools"
```

Key conventions enforced:
- Use `create` for persisted records; `build_stubbed` when persistence isn't needed
- Always assert inside the active `acme-test-01` tenant context
- Use VCR cassettes with `:deepseek` tag for AI agent tests
- Use `change` matcher for state mutations, not manual before/after assertions

### `/jest-rtl-patterns` — Jest + React Testing Library Patterns

Teaches project-specific Jest conventions: user-centric queries, inline render helpers, manual CJS mocks, `userEvent` over `fireEvent`. Triggered whenever writing or modifying frontend tests.

```
# Load explicitly when writing frontend tests
/jest-rtl-patterns

# Triggered automatically when you say:
"Write tests for app/frontend/features/Chat/Conversation/AIAvatar.jsx"
"Add coverage to the useConversation hook"
```

Key conventions enforced:
- Query by role/label/text — never by test ID unless unavoidable
- Use `userEvent.setup()` for all interactions
- Mock at the module boundary (`jest.mock('./api')`), not inside tests
- Test what the user sees, not component internal state

---

# LICENSE
