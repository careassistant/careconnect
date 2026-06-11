# frozen_string_literal: true

# Run pnpm install before asset compilation so vite can find its binary.
# node_modules is in linked_dirs, so the install persists across releases.

PNPM_BIN = "$HOME/.local/share/pnpm/pnpm"

before "rails:assets:precompile", "pnpm:install"

namespace :pnpm do
  desc "Install JS dependencies with pnpm"
  task :install do
    on roles(:web) do
      within release_path do
        execute PNPM_BIN, "install", "--frozen-lockfile"
      end
    end
  end
end
