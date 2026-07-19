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

### Download the in-browser classifier assets

The chat UI runs a local classifier in the browser (e5-small embeddings via transformers.js). Its model (~129 MB) and the onnxruntime-web wasm (~60 MB) are served from `public/models` and `public/ort`, which are gitignored — download them once per environment:

```sh
pnpm fetch:model
```

Re-run it after upgrading `@huggingface/transformers` (the ORT wasm must match the bundled onnxruntime-web version). If the assets are missing, chat still works — the classifier warm-up fails with a console warning and every turn falls back to server-side classification.

On servers this is provisioned by Capistrano (`public/models` and `public/ort` are linked_dirs, so it survives releases):

```sh
cap production classifier:fetch_model
```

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

### Accessing via a custom domain (lvh.test)

Some browser APIs (mic dictation, WebAuthn/biometric login) only work in a
[secure context](https://developer.mozilla.org/en-US/docs/Web/Security/Secure_Contexts) —
that's satisfied by `http://localhost` automatically, but not by another
hostname unless it's served over HTTPS. To test those features under a
real-looking domain, this app runs behind [puma-dev](https://github.com/puma/puma-dev),
which reverse-proxies `lvh.test` (a domain that always resolves to `127.0.0.1`)
to the Rails server on port 3000, over both HTTP and HTTPS with its own local CA.

1. `brew install puma-dev && sudo puma-dev -setup`
2. Point it at this app: `echo 3000 > ~/.puma-dev/lvh`
3. Start the app with HTTPS enabled for the Vite dev server too, so its HMR
   client and assets match the page's protocol:
   ```sh
   VITE_RUBY_HTTPS=true bin/dev
   ```
4. Visit <https://lvh.test/app>.

`lvh.test` is already allow-listed in `vite.config.ts`'s `server.allowedHosts`
(Vite blocks requests from hosts it doesn't recognize by default). If you use
a different custom domain, add it there too.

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

> [!TIP]
> puma-dev -install -d lvh.test:vite.test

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
