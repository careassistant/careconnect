# Capistrano Deployment — Design Spec

**Date:** 2026-06-08
**Status:** Approved
**Replaces:** Kamal (`config/deploy.yml`, `bin/deploy.sh`, `Dockerfile*`)

---

## Goal

Replace Docker/Kamal deployment with a native Capistrano deployment. Ruby runs directly on the server via RVM. Both the web process (Puma + nginx) and the job process (GoodJob) are managed as systemd services.

---

## Architecture

```
internet → nginx (:80/:443) → Puma (:3000) → Rails app
                                      ↑
                              systemd careconnect-web

background jobs:
  systemd careconnect-job → bundle exec good_job start
```

**Server:** `careconnect-sg-cpx32-1`
**Deploy user:** `deploy`
**Ruby:** `3.3.7` via RVM (user install)
**Deploy path:** `/home/deploy/careconnect`

---

## Directory Layout on Server

```
/home/deploy/careconnect/
  releases/
    20260608120000/     ← each deploy is a timestamped release dir
    20260607110000/
  current/              ← symlink → latest release
  shared/
    .env.production     ← secrets (never in git)
    config/master.key
    log/
    tmp/pids/
    tmp/cache/
    tmp/sockets/
    public/uploads/
    node_modules/
```

---

## Deploy Sequence

`cap production deploy` runs these steps in order:

1. `git clone` / fast-forward from `git@github.com:careassistant/careconnect.git` (branch: `master`)
2. RVM activates `ruby-3.3.7`
3. `bundle install --deployment --quiet`
4. `rake assets:precompile`
5. `rake db:migrate`
6. Flip `current/` symlink to the new timestamped release
7. `sudo systemctl restart careconnect-web`
8. `sudo systemctl restart careconnect-job`
9. Prune old releases, keeping 5

---

## Files

### New files

| Path | Purpose |
|------|---------|
| `Capfile` | Plugin require statements |
| `config/deploy.rb` | Shared deploy settings (repo, Ruby version, linked files) |
| `config/deploy/production.rb` | Production server + SSH options |
| `lib/capistrano/tasks/systemd.rake` | Custom tasks: restart web + job via systemd |
| `lib/capistrano/templates/careconnect-web.service` | Puma systemd unit (reference, placed on server once) |
| `lib/capistrano/templates/careconnect-job.service` | GoodJob systemd unit (reference, placed on server once) |
| `lib/capistrano/templates/careconnect-nginx.conf` | nginx vhost template (reference, placed on server once) |

### Modified files

| Path | Change |
|------|--------|
| `Gemfile` | Add 4 capistrano gems to `:development` group |

### Removed files

| Path | Reason |
|------|--------|
| `config/deploy.yml` | Kamal config, no longer needed |
| `bin/deploy.sh` | Kamal deploy wrapper, replaced by `cap production deploy` |
| `Dockerfile` | No longer deploying via Docker |
| `Dockerfile.base` | No longer deploying via Docker |
| `Dockerfile.libtorch` | No longer deploying via Docker |
| `Dockerfile.libpostal` | No longer deploying via Docker |

---

## Gem Changes

Add to `Gemfile` in the `:development` group:

```ruby
gem "capistrano", "~> 3.19", require: false
gem "capistrano-rails", "~> 1.6", require: false
gem "capistrano-rvm", require: false
gem "capistrano-bundler", "~> 2.1", require: false
```

---

## Capfile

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

Dir.glob("lib/capistrano/tasks/*.rake").each { |r| import r }
```

---

## config/deploy.rb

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

---

## config/deploy/production.rb

```ruby
# frozen_string_literal: true

server "careconnect-sg-cpx32-1",
  user: "deploy",
  roles: %w[web job db],
  ssh_options: { forward_agent: true }

set :rails_env, "production"
```

---

## lib/capistrano/tasks/systemd.rake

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

---

## systemd Unit Files (server setup — placed once)

### careconnect-web.service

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

### careconnect-job.service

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

---

## nginx Config (server setup — placed once)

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

---

## Server Setup (One-Time Steps)

These steps are performed once before the first `cap production deploy`:

```bash
# 1. Install RVM + Ruby 3.3.7 on server (as deploy user)
ssh deploy@careconnect-sg-cpx32-1
gpg --recv-keys ...  # RVM GPG keys
\curl -sSL https://get.rvm.io | bash -s stable
rvm install ruby-3.3.7
rvm use ruby-3.3.7 --default

# 2. Create deploy directory and shared files
mkdir -p /home/deploy/careconnect/shared/{log,tmp/pids,tmp/cache,tmp/sockets,public/uploads,node_modules}
mkdir -p /home/deploy/careconnect/shared/config
# Copy .env.production and config/master.key to shared/

# 3. Install nginx
sudo apt install nginx
# Place careconnect-nginx.conf in /etc/nginx/sites-available/careconnect
# ln -s /etc/nginx/sites-available/careconnect /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx

# 4. Install systemd services
sudo cp careconnect-web.service /etc/systemd/system/
sudo cp careconnect-job.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable careconnect-web careconnect-job

# 5. Allow deploy user to restart services without password
# Add to /etc/sudoers.d/careconnect:
deploy ALL=(ALL) NOPASSWD: /bin/systemctl restart careconnect-web, /bin/systemctl restart careconnect-job
```

---

## Deployment Command

```bash
cap production deploy

# Deploy a specific branch:
BRANCH=my-branch cap production deploy
```

---

## What Is Removed

- Kamal is removed from the deploy workflow. The `gem "kamal"` line in `Gemfile` can stay (it's `require: false`) or be removed.
- Docker images are no longer built or pushed.
- The local Docker registry accessory on the server is no longer needed.
