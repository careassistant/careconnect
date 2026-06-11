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

Run the setup script from your local machine. It handles all steps below automatically:

```bash
bin/deploy-init careconnect.example.com
# or with explicit server:
bin/deploy-init deploy@careconnect-sg-cpx32-1 careconnect.example.com admin@example.com
```

Requires `config/master.key`, `config/credentials/production.key`, and `.env.production` to exist locally before running.

---

The steps the script performs, for reference:

### 1. Install RVM + Ruby (as `deploy` user)

> No pre-built binary exists for ubuntu/26.04, so Ruby is compiled from source. Install build dependencies first so RVM doesn't need to sudo apt-get during compilation.

```bash
ssh deploy@careconnect-sg-cpx32-1

# Install build dependencies (passwordless sudo set up by init.bash)
sudo apt-get install -y build-essential libssl-dev libreadline-dev zlib1g-dev libffi-dev libyaml-dev

gpg --keyserver keyserver.ubuntu.com --recv-keys 409B6B1796C275462A1703113804BB82D39DC0E3 7D2BAF1CF37B13E2069D6956105BD0E739499BDB
\curl -sSL https://get.rvm.io | bash -s stable
source ~/.rvm/scripts/rvm
rvm autolibs disable  # deps already installed above
rvm install ruby-3.3.7
rvm use ruby-3.3.7 --default
gem install bundler --no-document
```

### 2. Install pnpm

```bash
curl -fsSL https://get.pnpm.io/install.sh | sh -
```

> The install script appends pnpm to `~/.bashrc`. Capistrano SSH sessions are non-interactive and won't source that file — `config/deploy.rb` sets `:default_env` to include `~/.local/share/pnpm` on PATH so deploys find pnpm regardless.

### 3. Create shared directory structure

```bash
mkdir -p /home/deploy/careconnect/shared/{log,tmp/pids,tmp/cache,tmp/sockets,public/uploads,storage,public/vite}
mkdir -p /home/deploy/careconnect/shared/config/credentials
```

### 4. Upload secrets

```bash
# From your local machine:
scp config/master.key deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/config/master.key
scp config/credentials/production.key deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/config/credentials/production.key
scp .env.production deploy@careconnect-sg-cpx32-1:/home/deploy/careconnect/shared/.env.production
```

### 5. Install nginx

From your **local machine**, scp the template to the server:

```bash
scp lib/capistrano/templates/careconnect-nginx.conf deploy@careconnect-sg-cpx32-1:~/careconnect-nginx.conf
```

Then on the server:

```bash
sudo apt install nginx

# Replace YOUR_DOMAIN with the real domain in the config before enabling:
sed -i 's/YOUR_DOMAIN/yourdomain.com/g' ~/careconnect-nginx.conf

sudo cp ~/careconnect-nginx.conf /etc/nginx/sites-available/careconnect
sudo ln -s /etc/nginx/sites-available/careconnect /etc/nginx/sites-enabled/careconnect
sudo nginx -t && sudo systemctl reload nginx
```

> The template is pre-configured for HTTPS (port 443 + HTTP→HTTPS redirect). The SSL cert paths will be populated automatically when you run `certbot --nginx` in step 6.

### 6. Set up SSL with Let's Encrypt

> Requires the domain's DNS A record to point to this server before running certbot.

Uses `--webroot` so Puma doesn't need to be running during certificate issuance or renewal. nginx serves the ACME challenge files from `/var/www/certbot` directly.

```bash
sudo apt install certbot

sudo certbot certonly \
  --webroot \
  --webroot-path /var/www/certbot \
  --non-interactive \
  --agree-tos \
  --email you@example.com \
  -d yourdomain.com
```

Verify auto-renewal works:

```bash
sudo certbot renew --dry-run
```

### 7. Install systemd services

```bash
sudo cp ~/careconnect/current/lib/capistrano/templates/careconnect-web.service /etc/systemd/system/
sudo cp ~/careconnect/current/lib/capistrano/templates/careconnect-job.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable careconnect-web careconnect-job
```

### 8. Allow deploy user to restart services without a password

Create `/etc/sudoers.d/careconnect`:

```
deploy ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart careconnect-web, /usr/bin/systemctl restart careconnect-job
```

### 9. Run the first deploy

From your local machine:

```bash
cap production deploy
```

Then start services for the first time:

```bash
ssh deploy@careconnect-sg-cpx32-1 "sudo systemctl start careconnect-web careconnect-job"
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
