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

### ollama

```
ollama pull llama3.2
ollama serve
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

# Good job

```
bundle exec good_job start
```

# Testing

> [!TIP] VCR testing
> example with `vcr: { tag: :rerecord }` resets and rerecord cassettes
> remove the tag once test is satified
> source: [vcr tag rerecord](https://github.com/vcr/vcr/discussions/864#discussioncomment-3609844)

## ENV RERECORD_CASSETTES

```sh
RERECORD_CASSETTES=1 bundle exec rspec --tag=deepseek spec/ai_agents/provider/operation_agent_spec.rb
```

# Semantic Logging

https://logger.rocketjob.io/api.html

```
logger.debug("Calling Supplier", request: "update", user: "Jack")
```

```
SemanticLogger.tagged(user: "Jack", zip_code: 12345) do
  # All log entries in this block will include the above named tags
  logger.debug("Hello World")
end
```

# Import map

```
bin/importmapt pin @rails/ujs
```
