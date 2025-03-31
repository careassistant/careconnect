# care_connect

This is a Rails 8.0 app.

## Prerequisites

This project requires:

- Ruby (see [.ruby-version](./.ruby-version)), preferably managed using [rbenv](https://github.com/rbenv/rbenv)
- Node 20 (LTS) or newer
- Yarn 1.x (classic)
- PostgreSQL must be installed and accepting connections

On macOS, these [Homebrew](http://brew.sh) packages are recommended:

```
brew install rbenv
brew install node
brew install yarn
brew install postgresql@17
brew install pgvector
brew install pytorch
brew install go-feature-flag-relay-proxy
```

### install specific libtorch version 2.6

```
cd vendor
curl -L https://download.pytorch.org/libtorch/cpu/libtorch-macos-arm64-2.6.0.zip > libtorch.zip
unzip -q libtorch.zip
```

```
bundle config build.torch-rb --with-torch-dir=$(pwd)/vendor/libtorch
```

### vLLM

```
cd ~/
uv venv vllm --python 3.12 --seed
source ~/vllm/bin/activate
```

```
git clone https://github.com/vllm-project/vllm.git
cd vllm
pip install -r requirements/cpu.txt
pip install -e .
```

```
export VLLM_CPU_KVCACHE_SPACE=80
export VLLM_CPU_OMP_THREADS_BIND=0-29
vllm serve facebook/opt-125m
vllm serve ZySec-AI/gemma-3-27b-tools --enable-auto-tool-choice --tool-call-parser hermes
vllm serve Qwen/Qwen2.5-1.5B-Instruct
vllm serve NousResearch/Hermes-2-Pro-Llama-3-8B --chat-template examples/tool_chat_template_hermes.jinja --enable-auto-tool-choice --tool-call-parser hermes
```

#### list of available models

http://localhost:8000/v1/models

### ollama

```
ollama pull llama3.2
ollama serve
```

### go-feature-flag-relay-proxy

```
go-feature-flag-relay-proxy --config config/goff-proxy.yml &
```

## Getting started

### bin/setup

Run this script to install necessary dependencies and prepare the Rails app to be started for the first time.

```
bin/setup
```

> [!TIP]
> The `bin/setup` script is idempotent and is designed to be run often. You should run it every time you pull code that introduces new dependencies or makes other significant changes to the project.

### Run the app!

Start the Rails server with this command:

```
bin/dev
```

The app will be located at <http://localhost:3000/>.

## Development

Use this command to run the full suite of automated tests and lint checks:

```
bin/rake
```

> [!TIP]
> Rake allows you to run all checks in parallel with the `-m` option. This is much faster, but since the output is interleaved, it may be harder to read.

```
bin/rake -m
```

### Fixing lint issues

Some lint issues can be auto-corrected. To fix them, run:

```
bin/rake fix
```

> [!WARNING]
> A small number of Rubocop's auto-corrections are considered "unsafe" and may
> occasionally produce incorrect results. After running `fix`, you should
> review the changes and make sure the code still works as intended.
