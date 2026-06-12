require "shellwords"

# Capistrano release versioning + GitHub publish
#
# master branch  → v{major}.{minor+1}           (full release)
# other branches → v{major}.{minor+1}-rc-{branch} (pre-release)
#
# Flow:
#   1. release:compute_version  — before deploy starts, derive & store version
#   2. release:write_env_local  — after code is updated, write .env.local to release dir
#   3. release:publish          — after deploy finishes, tag git + create GitHub release
#
# NOTE: .env.local is loaded in production.rb via Dotenv.load(".env.local") so that
# RELEASE_VERSION is available to the app (used in config/application.rb log_tags).

namespace :release do
  task :check_dependencies do
    %w[git gh].each do |cmd|
      path = `which #{cmd} 2>/dev/null`.strip
      if path.empty?
        $stderr.puts "ERROR: #{cmd} is required but not found in PATH. Aborting."
        exit 1
      end
      set :"#{cmd}_bin", path
    end
  end

  task :compute_version do
    run_locally do
      raw = capture(:git, "tag", "--sort=-version:refname").strip.lines.first&.strip.to_s rescue ""
      if raw =~ /v?(\d+)\.(\d+)/
        major = $1.to_i
        minor = $2.to_i
      else
        major = 0
        minor = 0
      end

      if minor >= 99
        major += 1
        minor  = 1
      else
        minor += 1
      end

      base    = "v#{major}.#{format('%02d', minor)}"
      branch  = fetch(:branch, "master").to_s
      version = if branch == "master"
        base
      else
        safe     = branch.gsub(/[^a-zA-Z0-9._-]/, "-")
        existing = `git tag -l "#{base}-rc*-#{safe}"`.strip.lines.map(&:strip).reject(&:empty?)
        counters = existing.filter_map { |t| t[/#{Regexp.escape(base)}-rc(\d+)-#{Regexp.escape(safe)}$/, 1]&.to_i }
        next_rc  = (counters.max || 0) + 1
        "#{base}-rc#{next_rc}-#{safe}"
      end

      set :release_version, version
      info "Release version: #{version}"
    end
  end

  task :write_env_local do
    version = fetch(:release_version)
    on roles(:web) do
      upload! StringIO.new("RELEASE_VERSION=#{version}\n"), "#{release_path}/.env.local"
    end
  end

  task :publish do
    run_locally do
      version = fetch(:release_version)
      branch  = fetch(:branch, "master").to_s

      existing = capture(:git, "tag", "-l", version).strip
      if existing == version
        warn "Tag #{version} already exists — skipping publish."
        next
      end

      message = capture(:git, "log", "-1", "--pretty=%B").strip.lines.first&.strip.to_s
      execute "git tag -a #{Shellwords.escape(version)} -m #{Shellwords.escape(message)}"
      execute :git, "push", "origin", version

      flags = ["--title", version, "--generate-notes"]
      flags << "--prerelease" unless branch == "master"
      execute fetch(:gh_bin), "release", "create", version, *flags
    end
  end
end

before "deploy:starting", "release:check_dependencies"
before "deploy:starting", "release:compute_version"
after  "deploy:updated",  "release:write_env_local"
after  "deploy:finished", "release:publish"
