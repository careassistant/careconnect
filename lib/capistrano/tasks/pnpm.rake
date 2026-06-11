# frozen_string_literal: true

# Run pnpm install before asset compilation so vite can find its binary.
# node_modules is in linked_dirs, so the install persists across releases.

before "deploy:compile_assets", "pnpm:install"

namespace :pnpm do
  desc "Install JS dependencies with pnpm"
  task :install do
    on roles(:web) do
      within release_path do
        # pnpm is on PATH via default_env: /home/deploy/.local/share/pnpm
        execute :pnpm, "install", "--frozen-lockfile"
      end
    end
  end
end
