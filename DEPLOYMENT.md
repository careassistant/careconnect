# Deployment

> [!IMPORTANT]
> root@5.223.94.89
> root@careconnect-sg-cpx32-1

## First-time server setup

> kamal setup

Before the first `bin/deploy.sh`, the registry accessory must be running on the server:

```bash
# 1. Set a postgres password (if not already set)
ssh deploy@careconnect-sg-cpx32-1 "sudo -u postgres psql -c \"ALTER USER postgres PASSWORD 'YOUR_PASSWORD';\""

# 2. Boot the local Docker registry on the server
kamal accessory boot registry

# 3. Verify it's running
ssh deploy@careconnect-sg-cpx32-1 "docker ps | grep registry"
```

Then deploy normally:

```bash
export DATABASE_URL="postgres://postgres:YOUR_PASSWORD@host.docker.internal:5432/care_connect"
bash bin/deploy.sh
```

`bin/deploy.sh` opens an SSH tunnel to the server's registry at `localhost:5000`, deploys, then closes the tunnel.

---

## Environment variables

These environment variables affect how the app functions when deployed in production.

- `BASIC_AUTH_USERNAME` - If this and `BASIC_AUTH_PASSWORD` are present, visitors must use these credentials to access the app
- `BASIC_AUTH_PASSWORD`
- `RAILS_DISABLE_SSL` - Disable HSTS and secure cookies
- `RAILS_ENV` **REQUIRED** - "production" or "staging"
- `RAILS_MAX_THREADS` - Number of threads per Puma process (default: 3)
- `SECRET_KEY_BASE` **REQUIRED** - Unique, secret key used to encrypt and sign cookies and other sensitive data
- `WEB_CONCURRENCY` - Number of Puma processes (default: 1)
