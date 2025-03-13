# frozen_string_literal: true

source "https://rubygems.org"

gem "anthropic"
gem "action_policy"
gem "bootsnap", require: false
gem "chronic"
gem "csv"
gem "countries", require: "countries/global"
gem "devise"
gem "dry-initializer"
gem "dry-monads"
gem "dry-matcher"
gem "dry-transaction"
gem "dry-container"
gem "dry-struct"
gem "faraday"
gem "good_migrations"
gem "good_job"
gem "hashid-rails"
gem "importmap-rails"
gem "ice_cube"
gem "icalendar" # https://stackoverflow.com/a/40407600
gem "jbuilder"
gem "kamal", require: false
gem "langchainrb", "0.19.0"
gem "nameable"
gem "nanoid"
gem "neighbor"
gem "omniauth"
gem "omniauth-rails_csrf_protection"
gem "pg", "~> 1.1"
gem "phonelib"
gem "propshaft"
gem "puma", ">= 5.0"
# gem "rack-attack"
gem "rails", "~> 8.0.1"
# gem "rails-healthcheck"
gem "rrule"
gem "ruby-openai"
gem "ruby_postal", require: "ruby_postal/parser"
gem "solid_cable"
gem "solid_cache"
gem "solid_queue"
gem "thruster", require: false
gem "tzinfo-data", platforms: %i[windows jruby]
gem "working_hours"

group :development, :test do
  gem "brakeman", require: false
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
  # gem "debug", require: false, group: :development, platforms: :mri
  gem "dotenv", ">= 3.0"
  gem "factory_bot_rails"
  gem "faker"
  gem "pry-doc"
  gem "pry-rails" # Enable pry in console automatically
  gem "pry-stack_explorer" # Enable pry in console automatically
  gem "rspec-rails"
end

group :development do
  gem "awesome_print"
  gem "bundler-audit", require: false
  gem "erb_lint", require: false
  gem "i18n-debug"
  gem "letter_opener"
  gem "pgcli-rails"
  gem "rubocop", require: false
  gem "rubocop-capybara", require: false
  gem "rubocop-factory_bot", require: false
  gem "rubocop-performance", require: false
  gem "rubocop-rails", require: false
  gem "web-console"
end

group :test do
  gem "capybara", require: false
  gem "capybara-lockstep", require: false
  gem "database_cleaner-active_record"
  # gem "database_cleaner-redis"
  gem "selenium-webdriver", require: false
  gem "vcr"
  gem "webmock"
  gem "rspec-its"
end
