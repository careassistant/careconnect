# frozen_string_literal: true

namespace :systemd do
  desc "Restart Puma web service"
  task :restart_web do
    on roles(:web) do
      execute :sudo, "systemctl restart careconnect-web"
    end
  end

  desc "Restart GoodJob service"
  task :restart_job do
    on roles(:job) do
      execute :sudo, "systemctl restart careconnect-job"
    end
  end
end

after "deploy:published", "systemd:restart_web"
after "deploy:published", "systemd:restart_job"
