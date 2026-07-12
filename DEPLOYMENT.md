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

Run the setup script from your local machine. It handles all steps automatically:

```bash
bin/deploy-init assistantai.care
# or with explicit server:
bin/deploy-init deploy@careconnect-sg-cpx32-1 assistantai.care jibes-spate-4a@icloud.com
```

**Prerequisites** — must exist locally before running:
- `config/master.key`
- `config/credentials/production.key`
- `.env.production`

The script will prompt for a GitHub Personal Access Token (repo read scope) during step 2.

---

The steps the script performs, for reference:

### 0. Grant `deploy` passwordless sudo (as root)

The script SSHes as `root` to write `/etc/sudoers.d/careconnect` with `NOPASSWD: ALL`. This is replaced with a restricted entry in step 9. Skipped if `deploy` already has passwordless sudo.

### 1. RVM + Ruby 3.3.7 (as `deploy` user)

No pre-built binary exists for ubuntu/26.04, so Ruby is compiled from source. Build dependencies are pre-installed so RVM doesn't need to run its own `sudo apt-get` during compilation.

```bash
sudo apt-get install -y build-essential libssl-dev libreadline-dev zlib1g-dev libffi-dev libyaml-dev
gpg --keyserver keyserver.ubuntu.com --recv-keys 409B6B1796C275462A1703113804BB82D39DC0E3 7D2BAF1CF37B13E2069D6956105BD0E739499BDB
\curl -sSL https://get.rvm.io | bash -s stable
source ~/.rvm/scripts/rvm
rvm autolibs disable
rvm install ruby-3.3.7
rvm use ruby-3.3.7 --default
gem install bundler --no-document
```

### 2. GitHub access (HTTPS + PAT)

Stores a GitHub Personal Access Token in `~/.git-credentials` so Capistrano can clone the repo over HTTPS. The script prompts for the token and verifies access before continuing.

Create a PAT at: https://github.com/settings/tokens/new?scopes=repo&description=careconnect-deploy

### 3. pnpm

```bash
curl -fsSL https://get.pnpm.io/install.sh | sh -
```

`config/deploy.rb` adds `~/.local/share/pnpm` to `PATH` in `:default_env` so Capistrano SSH sessions (non-interactive, won't source `~/.bashrc`) can find pnpm.

### 4. Shared directory structure

```bash
mkdir -p /home/deploy/careconnect/shared/{log,tmp/pids,tmp/cache,tmp/sockets,public/uploads,storage,public/vite}
mkdir -p /home/deploy/careconnect/shared/config/credentials
```

### 5. Upload secrets

```bash
# From your local machine:
scp config/master.key            deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/config/master.key
scp config/credentials/production.key deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/config/credentials/production.key
scp .env.production              deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/.env.production
```

### 6. nginx

Installs nginx, writes a minimal HTTP-only config (no SSL references) so `nginx -t` passes before the cert exists, then symlinks and reloads.

```bash
sudo apt install -y nginx
sudo mkdir -p /var/www/certbot
# minimal config written to /etc/nginx/sites-available/careconnect
sudo ln -s /etc/nginx/sites-available/careconnect /etc/nginx/sites-enabled/careconnect
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t && sudo systemctl reload nginx
```

After certbot succeeds (step 7), the script replaces the config with the full SSL template from `lib/capistrano/templates/careconnect-nginx.conf`.

> **Hetzner Load Balancer:** The template uses `proxy_protocol` on ports 80 and 443. Replace `YOUR_LB_IP` in the template with the LB's private network IP before running the script (or edit `/etc/nginx/sites-available/careconnect` on the server after).

### 7. Let's Encrypt SSL

Requires the domain's DNS A record to point to this server before running. Uses `--webroot` so Puma does not need to be running during certificate issuance or renewal — nginx serves ACME challenge files from `/var/www/certbot` directly.

```bash
sudo apt install -y certbot
sudo certbot certonly \
  --webroot \
  --webroot-path /var/www/certbot \
  --non-interactive \
  --agree-tos \
  --email you@example.com \
  -d yourdomain.com
```

Skipped if a valid cert already exists. After issuance the full SSL nginx config is written and nginx is reloaded.

Verify auto-renewal:

```bash
sudo certbot renew --dry-run
```

### 8. systemd services

```bash
sudo cp /tmp/careconnect-web.service /etc/systemd/system/careconnect-web.service
sudo cp /tmp/careconnect-job.service /etc/systemd/system/careconnect-job.service
sudo systemctl daemon-reload
sudo systemctl enable careconnect-web careconnect-job
```

### 9. sudoers (restricted)

Replaces the `NOPASSWD: ALL` entry from step 0 with a minimal entry that only allows restarting the two app services:

```
deploy ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart careconnect-web, /usr/bin/systemctl restart careconnect-job
```

### 10. Run the first deploy

From your local machine:

```bash
cap production deploy
```

Then start services for the first time:

```bash
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl start careconnect-web careconnect-job"
```

### 11. Download the in-browser classifier + Whisper mic-dictation assets

The chat UI's browser classifier and mic dictation both run on-device models served as static files from `public/models` and `public/ort` (both Capistrano `linked_dirs`, so this is a once-per-environment step). A single command fetches everything (run after the first deploy — it executes `pnpm fetch:model` inside the current release):

```bash
cap production classifier:fetch_model
```

This downloads into `public/models`:
- `Xenova/multilingual-e5-small` — classifier embedding model (~129 MB)
- `Xenova/whisper-tiny.en` — English-only mic dictation (~41 MB)
- `Xenova/whisper-tiny` — multilingual mic dictation, provisioned alongside but not switched to by default (~42 MB)

and the shared onnxruntime-web wasm runtime into `public/ort` (~60 MB), used by both the classifier and Whisper.

Re-run it after upgrading `@huggingface/transformers` so the wasm matches the bundled onnxruntime-web version. If the assets are missing, chat still works — the browser classifier fails its warm-up and every turn falls back to server-side classification, and mic dictation fails its warm-up and surfaces a "Transcription failed" error if tapped. Both features are also gated behind `CHAT_CLASSIFIER_ENABLED` / `CHAT_MIC_DICTATION_ENABLED` (see [Environment variables](#environment-variables)) — leave the relevant flag off if you haven't fetched the corresponding assets yet.

## Operations

### Pre-migration check: active customer-day unique index (2026-07-10)

Migration `20260710090000` adds a partial unique index on
`calendar_events (customer_type, customer_id, list_date)` for active statuses
(0 upcoming, 3 in_session, 4 tentative). If production data contains a
customer with two active events on the same `list_date`, the migration fails.
Check per tenant before deploying:

```sql
SELECT customer_type, customer_id, list_date, COUNT(*)
FROM calendar_events
WHERE customer_id IS NOT NULL AND status IN (0, 3, 4)
GROUP BY 1, 2, 3 HAVING COUNT(*) > 1;
```

Resolve duplicates by cancelling (`status = 1`) the stale rows.

### Service control

```bash
# Status
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl status careconnect-web careconnect-job"

# Restart
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl restart careconnect-web"
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl restart careconnect-job"
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl restart careconnect-web careconnect-job"

# Stop / Start
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl stop careconnect-web careconnect-job"
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl start careconnect-web careconnect-job"
```

Or via Capistrano (restarts both after every deploy automatically):

```bash
cap production systemd:restart_web
cap production systemd:restart_job
```

### Logs

```bash
# Rails app log (tailed)
ssh deploy@careconnect-sg-cpx32-1 "tail -f /home/deploy/careconnect/current/log/production.log"

# Puma web process (systemd journal)
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u careconnect-web -f"
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u careconnect-web -n 100"

# GoodJob worker process (systemd journal)
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u careconnect-job -f"
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u careconnect-job -n 100"

# nginx access + error logs
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u nginx -f"
ssh deploy@careconnect-sg-cpx32-1 "sudo tail -f /var/log/nginx/error.log"

# All services together (last 50 lines each)
ssh deploy@careconnect-sg-cpx32-1 "sudo journalctl -u careconnect-web -u careconnect-job -u nginx -n 50"
```

### Rails console

```bash
ssh deploy@careconnect-sg-cpx32-1
cd /home/deploy/careconnect/current
~/.rvm/bin/rvm ruby-3.3.7 do bundle exec rails console -e production
```

### Database console

```bash
ssh deploy@careconnect-sg-cpx32-1
cd /home/deploy/careconnect/current
~/.rvm/bin/rvm ruby-3.3.7 do bundle exec rails dbconsole -e production
```

### Run a one-off rake task

```bash
ssh deploy@careconnect-sg-cpx32-1
cd /home/deploy/careconnect/current
~/.rvm/bin/rvm ruby-3.3.7 do bundle exec rake <task> RAILS_ENV=production
```

### Check GoodJob queue

```bash
ssh deploy@careconnect-sg-cpx32-1 "psql \$DATABASE_URL -c \"SELECT queue_name, count(*) FROM good_jobs WHERE finished_at IS NULL GROUP BY queue_name;\""
```

## Rollback

```bash
cap production deploy:rollback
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
| `CHAT_CLASSIFIER_ENABLED` | | `true` to enable the in-browser chat classifier; requires the assets from step 11 |
| `CHAT_MIC_DICTATION_ENABLED` | | `true` to enable the mic dictation button; requires the Whisper assets from step 11 |
