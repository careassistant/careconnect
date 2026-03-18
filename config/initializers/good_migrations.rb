# frozen_string_literal: true

# good_migrations prevents autoloading app code in migrations.
# No exceptions are needed — migrations should only contain schema changes.
# To seed AI model data after migrating, run: rails ruby_llm:update_models
