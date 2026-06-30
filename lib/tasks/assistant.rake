# frozen_string_literal: true

namespace :assistant do
  desc "Export the browser classifier's example set + version hash to examples.json"
  task export_centroid_examples: :environment do
    out = Rails.root.join("app/frontend/features/Chat/classifier/examples.json")
    out.dirname.mkpath

    payload = {
      version: Assistant::CategoryCentroids.version,
      model: "Xenova/multilingual-e5-small",
      examples: Assistant::CategoryCentroids.frontend_examples
    }

    out.write("#{JSON.pretty_generate(payload)}\n")
    puts "Wrote #{out} (version #{payload[:version][0, 12]}…, #{payload[:examples].size} categories)"
  end
end
