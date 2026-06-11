# frozen_string_literal: true

lock "~> 3.19"

set :application, "careconnect"
set :repo_url, "https://github.com/careassistant/careconnect.git"
set :branch, ENV.fetch("BRANCH", "master")
set :deploy_to, "/home/deploy/careconnect"
set :keep_releases, 5

set :rvm_type, :user
set :rvm_ruby_version, "ruby-3.3.7"

set :linked_files, %w[.env.production config/master.key config/credentials/production.key]
set :linked_dirs, %w[log tmp/pids tmp/cache tmp/sockets public/uploads storage public/vite]

set :bundle_flags, "--quiet --local"

# pnpm is installed to ~/.local/share/pnpm by the install script, which only
# patches shell RC files — capistrano SSH sessions are non-interactive and won't
# source those. Ensure pnpm is on PATH so vite:install_dependencies can find it.
set :default_env, {
  "PATH" => "/home/deploy/.local/share/pnpm:/usr/local/bin:/usr/bin:/bin",
  "TORCH_DIR" => "/opt/libtorch"
}
