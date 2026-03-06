# frozen_string_literal: true

class EnablePgSearchExtension < ActiveRecord::Migration[8.0]
  def change
    # enable_extension "pg_search", schema: "paradedb"
  end
end
