# Capistrano Deployment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace Kamal/Docker deployment with a native Capistrano deployment targeting `careconnect-sg-cpx32-1` via SSH, managing Puma (web) and GoodJob (job) as systemd services behind nginx.

**Architecture:** Capistrano clones the app from GitHub, runs bundle/assets/migrations on the server under RVM ruby-3.3.7, flips a `current/` symlink, then restarts two systemd services. nginx proxies port 80 → Puma :3000.

**Tech Stack:** `capistrano ~> 3.19`, `capistrano-rails`, `capistrano-rvm`, `capistrano-bundler`, systemd, nginx, RVM, pnpm

---

## File Map

| Action | Path | Responsibility |
|--------|------|----------------|
| Modify | `Gemfile` | Add capistrano gems; remove `kamal`, `thruster` |
| Create | `Capfile` | Require capistrano plugins |
| Create | `config/deploy.rb` | Shared deploy settings (repo, Ruby, linked files) |
| Create | `config/deploy/production.rb` | Production server + SSH |
| Create | `lib/capistrano/tasks/systemd.rake` | Restart careconnect-web + careconnect-job after publish |
| Create | `lib/capistrano/tasks/node.rake` | pnpm install before assets:precompile |
| Create | `lib/capistrano/templates/careconnect-web.service` | Puma systemd unit (server reference, not auto-deployed) |
| Create | `lib/capistrano/templates/careconnect-job.service` | GoodJob systemd unit (server reference, not auto-deployed) |
| Create | `lib/capistrano/templates/careconnect-nginx.conf` | nginx vhost (server reference, not auto-deployed) |
| Modify | `DEPLOYMENT.md` | Replace Kamal docs with Capistrano + server setup instructions |
| Delete | `config/deploy.yml` | Kamal config, superseded |
| Delete | `bin/deploy.sh` | Kamal wrapper, superseded |
| Delete | `Dockerfile` | No longer deploying via Docker |
| Delete | `Dockerfile.base` | No longer deploying via Docker |
| Delete | `Dockerfile.libtorch` | No longer deploying via Docker |
| Delete | `Dockerfile.libpostal` | No longer deploying via Docker |
| Delete | `.dockerignore` | No longer deploying via Docker |
| Delete | `.kamal/` | Kamal secrets + hooks directory |

---

## Task 1: Add Capistrano gems, remove Kamal/Thruster

**Files:**
- Modify: `Gemfile:38` (remove kamal), `Gemfile:69` (remove thruster), `Gemfile:96-107` (add capistrano gems)

- [ ] **Step 1: Remove `kamal` and `thruster` from Gemfile**

In `Gemfile`, delete line 38:
```ruby
gem "kamal", require: false
```

Delete line 69 (becomes 68 after previous deletion):
```ruby
gem "thruster", require: false
```

- [ ] **Step 2: Add capistrano gems to the `:development` group**

In `Gemfile`, inside `group :development do` (currently lines 96–107), add after `gem "listen"`:
```ruby
gem "capistrano", "~> 3.19", require: false
gem "capistrano-rails", "~> 1.6", require: false
gem "capistrano-rvm", require: false
gem "capistrano-bundler", "~> 2.1", require: false
```

The `:development` group should end up looking like:
```ruby
group :development do
  gem "bundler-audit", require: false
  gem "erb_lint", require: false
  gem "letter_opener"
  gem "rubocop", require: false
  gem "rubocop-capybara", require: false
  gem "rubocop-factory_bot", require: false
  gem "rubocop-performance", require: false
  gem "rubocop-rails", require: false
  gem "web-console"
  gem "listen"
  gem "capistrano", "~> 3.19", require: false
  gem "capistrano-rails", "~> 1.6", require: false
  gem "capistrano-rvm", require: false
  gem "capistrano-bundler", "~> 2.1", require: false
end
```

- [ ] **Step 3: Run bundle install**

```bash
with-rvm bundle install
```

Expected: Gemfile.lock updated, output includes `capistrano`, `capistrano-rails`, `capistrano-rvm`, `capistrano-bundler` installed.

- [ ] **Step 4: Commit**

```bash
git add Gemfile Gemfile.lock
git commit -m "💎 Add capistrano gems, remove kamal and thruster"
```

---

## Task 2: Create Capfile

**Files:**
- Create: `Capfile`

- [ ] **Step 1: Create Capfile at project root**

```ruby
# frozen_string_literal: true

require "capistrano/setup"
require "capistrano/deploy"
require "capistrano/scm/git"
require "capistrano/bundler"
require "capistrano/rails/assets"
require "capistrano/rails/migrations"
require "capistrano/rvm"

install_plugin Capistrano::SCM::Git

Dir.glob("lib/capistrano/tasks/*.rake").each { |task_file| import task_file }
```

- [ ] **Step 2: Verify Capistrano loads**

```bash
with-rvm bundle exec cap --tasks 2>&1 | head -20
```

Expected: list of capistrano tasks (cap deploy, cap deploy:check, etc.) without errors.

- [ ] **Step 3: Commit**

```bash
git add Capfile
git commit -m "🔧 Add Capfile"
```

---

## Task 3: Create config/deploy.rb

**Files:**
- Create: `config/deploy.rb`

- [ ] **Step 1: Create config/deploy.rb**

```ruby
# frozen_string_literal: true

lock "~> 3.19"

set :application, "careconnect"
set :repo_url, "git@github.com:careassistant/careconnect.git"
set :branch, ENV.fetch("BRANCH", "master")
set :deploy_to, "/home/deploy/careconnect"
set :keep_releases, 5

set :rvm_type, :user
set :rvm_ruby_version, "ruby-3.3.7"

set :linked_files, %w[.env.production config/master.key]
set :linked_dirs, %w[log tmp/pids tmp/cache tmp/sockets public/uploads node_modules]

set :bundle_flags, "--deployment --quiet"
```

- [ ] **Step 2: Verify tasks still load cleanly**

```bash
with-rvm bundle exec cap --tasks 2>&1 | head -5
```

Expected: no errors.

- [ ] **Step 3: Commit**

```bash
git add config/deploy.rb
git commit -m "🔧 Add config/deploy.rb"
```

---

## Task 4: Create config/deploy/production.rb

**Files:**
- Create: `config/deploy/production.rb`

- [ ] **Step 1: Create the deploy directory**

```bash
mkdir -p config/deploy
```

- [ ] **Step 2: Create config/deploy/production.rb**

```ruby
# frozen_string_literal: true

server "careconnect-sg-cpx32-1",
  user: "deploy",
  roles: %w[web job db],
  ssh_options: { forward_agent: true }

set :rails_env, "production"
```

- [ ] **Step 3: Verify production stage is recognized**

```bash
with-rvm bundle exec cap -T production 2>&1 | head -5
```

Expected: task list for production stage, no errors.

- [ ] **Step 4: Commit**

```bash
git add config/deploy/production.rb
git commit -m "🔧 Add production deploy target"
```

---

## Task 5: Create systemd restart task

**Files:**
- Create: `lib/capistrano/tasks/systemd.rake`

- [ ] **Step 1: Create task directory**

```bash
mkdir -p lib/capistrano/tasks
```

- [ ] **Step 2: Create lib/capistrano/tasks/systemd.rake**

```ruby
# frozen_string_literal: true

namespace :systemd do
  desc "Restart Puma web service"
  task :restart_web do
    on roles(:web) do
      execute :sudo, "systemctl restart careconnect-web"
    end
  end

  desc "Restart GoodJob service"
  task :restart_job do
    on roles(:job) do
      execute :sudo, "systemctl restart careconnect-job"
    end
  end
end

after "deploy:published", "systemd:restart_web"
after "deploy:published", "systemd:restart_job"
```

- [ ] **Step 3: Verify tasks appear in task list**

```bash
with-rvm bundle exec cap --tasks 2>&1 | grep systemd
```

Expected:
```
cap systemd:restart_job  # Restart GoodJob service
cap systemd:restart_web  # Restart Puma web service
```

- [ ] **Step 4: Commit**

```bash
git add lib/capistrano/tasks/systemd.rake
git commit -m "🔧 Add systemd restart tasks"
```

---

## Task 6: Create node deps task

**Files:**
- Create: `lib/capistrano/tasks/node.rake`

- [ ] **Step 1: Create lib/capistrano/tasks/node.rake**

```ruby
# frozen_string_literal: true

namespace :deploy do
  desc "Install node dependencies via pnpm"
  task :install_node_deps do
    on roles(:web) do
      within release_path do
        execute :pnpm, "install", "--frozen-lockfile"
      end
    end
  end
end

before "deploy:assets:precompile", "deploy:install_node_deps"
```

- [ ] **Step 2: Verify task appears**

```bash
with-rvm bundle exec cap --tasks 2>&1 | grep node
```

Expected:
```
cap deploy:install_node_deps  # Install node dependencies via pnpm
```

- [ ] **Step 3: Commit**

```bash
git add lib/capistrano/tasks/node.rake
git commit -m "🔧 Add pnpm install task before asset precompile"
```

---

## Task 7: Create systemd service templates

**Files:**
- Create: `lib/capistrano/templates/careconnect-web.service`
- Create: `lib/capistrano/templates/careconnect-job.service`

These files are **reference templates** to be placed on the server once during initial setup. Capistrano does not push them on every deploy — only the `systemctl restart` calls run each deploy.

- [ ] **Step 1: Create templates directory**

```bash
mkdir -p lib/capistrano/templates
```

- [ ] **Step 2: Create lib/capistrano/templates/careconnect-web.service**

```ini
[Unit]
Description=CareConnect Web (Puma)
After=network.target postgresql.service

[Service]
Type=simple
User=deploy
WorkingDirectory=/home/deploy/careconnect/current
ExecStart=/home/deploy/.rvm/bin/rvm ruby-3.3.7 do bundle exec puma -C config/puma.rb
Restart=always
RestartSec=5
EnvironmentFile=/home/deploy/careconnect/shared/.env.production

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 3: Create lib/capistrano/templates/careconnect-job.service**

```ini
[Unit]
Description=CareConnect Job (GoodJob)
After=network.target postgresql.service careconnect-web.service

[Service]
Type=simple
User=deploy
WorkingDirectory=/home/deploy/careconnect/current
ExecStart=/home/deploy/.rvm/bin/rvm ruby-3.3.7 do bundle exec good_job start
Restart=always
RestartSec=5
EnvironmentFile=/home/deploy/careconnect/shared/.env.production

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 4: Commit**

```bash
git add lib/capistrano/templates/
git commit -m "🔧 Add systemd unit templates"
```

---

## Task 8: Create nginx config template

**Files:**
- Create: `lib/capistrano/templates/careconnect-nginx.conf`

This is a **reference template** to be placed on the server once during initial setup at `/etc/nginx/sites-available/careconnect`.

- [ ] **Step 1: Create lib/capistrano/templates/careconnect-nginx.conf**

```nginx
server {
    listen 80;
    server_name careconnect-sg-cpx32-1;

    root /home/deploy/careconnect/current/public;

    location ^~ /assets/ {
        gzip_static on;
        expires max;
        add_header Cache-Control public;
    }

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_redirect off;
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add lib/capistrano/templates/careconnect-nginx.conf
git commit -m "🔧 Add nginx vhost template"
```

---

## Task 9: Run RuboCop on new Ruby files

**Files:**
- `Capfile`, `config/deploy.rb`, `config/deploy/production.rb`, `lib/capistrano/tasks/systemd.rake`, `lib/capistrano/tasks/node.rake`

- [ ] **Step 1: Run RuboCop on new Ruby files**

```bash
with-rvm bundle exec rubocop Capfile config/deploy.rb config/deploy/production.rb lib/capistrano/tasks/systemd.rake lib/capistrano/tasks/node.rake
```

- [ ] **Step 2: Fix any offenses**

If RuboCop reports offenses, run autocorrect:

```bash
with-rvm bundle exec rubocop -A Capfile config/deploy.rb config/deploy/production.rb lib/capistrano/tasks/systemd.rake lib/capistrano/tasks/node.rake
```

Review any remaining non-auto-correctable offenses and fix manually.

- [ ] **Step 3: Commit if fixes were applied**

```bash
git add Capfile config/deploy.rb config/deploy/production.rb lib/capistrano/tasks/
git commit -m "🔧 Fix RuboCop offenses in Capistrano config"
```

---

## Task 10: Remove Kamal and Docker files

**Files:**
- Delete: `config/deploy.yml`, `bin/deploy.sh`, `Dockerfile`, `Dockerfile.base`, `Dockerfile.libtorch`, `Dockerfile.libpostal`, `.dockerignore`, `.kamal/`

- [ ] **Step 1: Delete Kamal and Docker files**

```bash
rm config/deploy.yml
rm bin/deploy.sh
rm Dockerfile Dockerfile.base Dockerfile.libtorch Dockerfile.libpostal
rm .dockerignore
rm -rf .kamal/
```

- [ ] **Step 2: Verify files are gone**

```bash
ls config/deploy.yml Dockerfile 2>&1
```

Expected: `No such file or directory` for both.

- [ ] **Step 3: Commit**

```bash
git add -u
git commit -m "🔥 Remove Kamal and Docker files"
```

Note: `git add -u` stages deletions only.

---

## Task 11: Update DEPLOYMENT.md

**Files:**
- Modify: `DEPLOYMENT.md`

- [ ] **Step 1: Replace DEPLOYMENT.md content**

Replace the entire file with:

```markdown
# Deployment

> [!IMPORTANT]
> Server: `deploy@careconnect-sg-cpx32-1`

## Deploying

```bash
cap production deploy

# Deploy a specific branch:
BRANCH=my-branch cap production deploy
```

## First-time server setup

Run these steps once on a fresh server before the first deploy.

### 1. Install RVM + Ruby (as `deploy` user)

```bash
ssh deploy@careconnect-sg-cpx32-1
gpg --keyserver keyserver.ubuntu.com --recv-keys 409B6B1796C275462A1703113804BB82D39DC0E3 7D2BAF1CF37B13E2069D6956105BD0E739499BDB
\curl -sSL https://get.rvm.io | bash -s stable
source ~/.rvm/scripts/rvm
rvm install ruby-3.3.7
rvm use ruby-3.3.7 --default
gem install bundler --no-document
```

### 2. Install pnpm

```bash
curl -fsSL https://get.pnpm.io/install.sh | sh -
```

### 3. Create shared directory structure

```bash
mkdir -p /home/deploy/careconnect/shared/{log,tmp/pids,tmp/cache,tmp/sockets,public/uploads,node_modules}
mkdir -p /home/deploy/careconnect/shared/config
```

### 4. Upload secrets

```bash
# From your local machine:
scp config/master.key deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/config/master.key
scp .env.production deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/.env.production
```

### 5. Install nginx

```bash
sudo apt install nginx
sudo cp /path/to/lib/capistrano/templates/careconnect-nginx.conf /etc/nginx/sites-available/careconnect
sudo ln -s /etc/nginx/sites-available/careconnect /etc/nginx/sites-enabled/careconnect
sudo nginx -t && sudo systemctl reload nginx
```

### 6. Install systemd services

```bash
sudo cp /path/to/lib/capistrano/templates/careconnect-web.service /etc/systemd/system/
sudo cp /path/to/lib/capistrano/templates/careconnect-job.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable careconnect-web careconnect-job
```

### 7. Allow deploy user to restart services without a password

Create `/etc/sudoers.d/careconnect`:

```
deploy ALL=(ALL) NOPASSWD: /bin/systemctl restart careconnect-web, /bin/systemctl restart careconnect-job
```

### 8. Run the first deploy

From your local machine:

```bash
cap production deploy
```

## Logs

```bash
# Tail app logs
ssh deploy@careconnect-sg-cpx32-1 "tail -f /home/deploy/careconnect/current/log/production.log"

# Systemd service status
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl status careconnect-web careconnect-job"

# nginx
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u nginx -f"
```

## Environment variables

Set these in `/home/deploy/careconnect/shared/.env.production` on the server:

| Variable | Required | Notes |
|----------|----------|-------|
| `RAILS_ENV` | ✓ | `production` |
| `SECRET_KEY_BASE` | ✓ | Run `bundle exec rails secret` to generate |
| `DATABASE_URL` | ✓ | `postgres://user:pass@localhost/care_connect` |
| `RAILS_MASTER_KEY` | ✓ | Contents of `config/master.key` |
| `MISTRAL_API_KEY` | ✓ | |
| `DEEPSEEK_API_KEY` | ✓ | |
| `REDIS_URL` | ✓ | `redis://localhost:6379/1` |
| `RAILS_MAX_THREADS` | | Puma thread count (default: 3) |
| `WEB_CONCURRENCY` | | Puma worker count (default: 1) |
| `GOOD_JOB_MAX_THREADS` | | GoodJob thread count (default: 5) |
| `RAILS_LOG_LEVEL` | | `debug` or `info` |
```

- [ ] **Step 2: Commit**

```bash
git add DEPLOYMENT.md
git commit -m "📝 Update DEPLOYMENT.md for Capistrano"
```

---

## Verification (after server setup)

Once the server is configured per the first-time setup steps:

```bash
# Dry-run check: verifies SSH + directory structure
with-rvm bundle exec cap production check

# Full deploy
with-rvm bundle exec cap production deploy

# Confirm services are running
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl status careconnect-web careconnect-job"
```
