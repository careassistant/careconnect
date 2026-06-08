# frozen_string_literal: true

namespace :deploy do
  desc "Install node dependencies via pnpm"
  task :install_node_deps do
    on roles(:web) do
      within release_path do
        execute :pnpm, "install", "--frozen-lockfile"
      end
    end
  end
end

before "deploy:assets:precompile", "deploy:install_node_deps"
