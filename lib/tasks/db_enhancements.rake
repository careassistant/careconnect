# lib/tasks/db_enhancements.rake

####### Important information ####################
# This file is used to setup a shared extensions #
# within a dedicated schema. This gives us the   #
# advantage of only needing to enable extensions #
# in one place.                                  #
#                                                #
# This task should be run AFTER db:create but    #
# BEFORE db:migrate.                             #
##################################################

namespace :db do
  desc 'Also create shared_extensions Schema'
  task :extensions => :environment  do
    # WARN: duplicate code also in Organization.setup_shared_extensions
    # TODO: refactor

    # Create Schema
    ActiveRecord::Base.connection.execute 'CREATE SCHEMA IF NOT EXISTS shared_extensions;'
    # Enable Hstore
    ActiveRecord::Base.connection.execute 'CREATE EXTENSION IF NOT EXISTS HSTORE SCHEMA shared_extensions;'
    # Enable UUID-OSSP
    ActiveRecord::Base.connection.execute 'CREATE EXTENSION IF NOT EXISTS "uuid-ossp" SCHEMA shared_extensions;'
    # Enable vector
    ActiveRecord::Base.connection.execute 'CREATE EXTENSION IF NOT EXISTS "vector" SCHEMA shared_extensions;'
    # Grant usage to public
    ActiveRecord::Base.connection.execute 'GRANT usage ON SCHEMA shared_extensions to public;'

    # Enable pg_search
    ActiveRecord::Base.connection.execute 'CREATE SCHEMA IF NOT EXISTS paradedb;'
    ActiveRecord::Base.connection.execute 'CREATE EXTENSION IF NOT EXISTS "pg_search" SCHEMA paradedb;'
    ActiveRecord::Base.connection.execute 'GRANT usage ON SCHEMA paradedb to public;'
  end
end

Rake::Task["db:create"].enhance do
  Rake::Task["db:extensions"].invoke
end

Rake::Task["db:test:purge"].enhance do
  Rake::Task["db:extensions"].invoke
end

Rake::Task["db:schema:dump"].enhance do
  next unless Rails.application.config.active_record.schema_format == :sql

  file = Rails.root.join("db/structure.sql")
  content = File.read(file)
    .gsub(/^\\[^\n]*\n/, "")
    .gsub(/^CREATE SCHEMA (\w+);$/) { "CREATE SCHEMA IF NOT EXISTS #{$1};" }
  File.write(file, content)
end
