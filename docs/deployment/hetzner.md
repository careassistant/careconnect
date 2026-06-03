> [!WARNING]
> DEPRECATED

# Deployment

## Environment variables

These environment variables affect how the app functions when deployed in production.

- `BASIC_AUTH_USERNAME` - If this and `BASIC_AUTH_PASSWORD` are present, visitors must use these credentials to access the app
- `BASIC_AUTH_PASSWORD`
- `RAILS_DISABLE_SSL` - Disable HSTS and secure cookies
- `RAILS_ENV` **REQUIRED** - "production" or "staging"
- `RAILS_MAX_THREADS` - Number of threads per Puma process (default: 3)
- `SECRET_KEY_BASE` **REQUIRED** - Unique, secret key used to encrypt and sign cookies and other sensitive data
- `WEB_CONCURRENCY` - Number of Puma processes (default: 1)

# Hetzner

ssh root@46.225.231.115

python3-pip install huggingface_hub

Use `pipx` — it handles the venv automatically:

```bash
apt install pipx
pipx install huggingface_hub
pipx ensurepath
source ~/.bashrc
```

Then use it:

```bash
huggingface-cli list-files Qwen/Qwen2.5-7B-Instruct-GGUF
```

Or if you just want to download without installing anything, use `wget` with the correct filename after checking the repo via browser, or use `curl` with the `--location` flag to follow redirects:

```bash
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/main/FILENAME.gguf"
```

```bash
~/.local/bin/hf download Qwen/Qwen2.5-7B-Instruct-GGUF \
  --include "qwen2.5-7b-instruct-q4_k_m*" \
  --local-dir /opt/models
```

# -----------------------------------------------
# 4. QUICK BENCHMARK
# -----------------------------------------------
```bash
echo "[4/6] Running quick benchmark..."
/opt/llama.cpp/build/bin/llama-bench \
  -m /opt/models/qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf \
  -p 512 \
  -n 128 \
  -t $(nproc)
```
