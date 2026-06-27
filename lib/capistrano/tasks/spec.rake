namespace :spec do
  desc "Run RSpec locally — abort deployment if tests fail"
  task :run do
    run_locally do
      info "Running RSpec…"
      begin
        if ENV.fetch('SKIP_RSPEC', '1') == '1'
          info "Skipping RSpec…"
        else
          execute "bundle exec rspec --format progress"
        end
      rescue SSHKit::Command::Failed => e
        error "RSpec failed — aborting deployment."
        raise Capistrano::ValidationError, e.message
      end
    end
  end
end

before "deploy:starting", "spec:run"
