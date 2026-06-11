# frozen_string_literal: true

server "careconnect-sg-cpx32-1",
  user: "deploy",
  roles: %w[web job db]

set :rails_env, "production"
