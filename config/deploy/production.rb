# frozen_string_literal: true

server "careconnect-sg-cpx32-1",
  user: "deploy",
  roles: %w[web job db],
  ssh_options: {forward_agent: true}

set :rails_env, "production"
