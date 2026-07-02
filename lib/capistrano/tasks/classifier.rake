# frozen_string_literal: true

# Classifier centroid deployment tasks.
#
# public/models (e5-small ONNX, ~129 MB) and public/ort (wasm, ~37 MB) are
# declared as linked_dirs in deploy.rb — they survive across releases without
# re-downloading. Provision them once per environment:
#
#   cap production classifier:fetch_model
#
# On every deploy, centroids are rebuilt from the live EXAMPLES so the version
# hash always matches what CategoryCentroids.version returns at runtime:
#
#   classifier:export_examples  → examples.json + version hash (from Ruby)
#   classifier:build_centroids  → centroids.e5small.json (embed + thresholds)
#   classifier:calibrate        → re-tune thresholds, write into centroids JSON
#
# These run after deploy:migrate (Ruby env + pnpm deps are ready by then).

after "deploy:migrate", "classifier:export_examples"
after "classifier:export_examples", "classifier:build_centroids"
after "classifier:build_centroids", "classifier:calibrate"

namespace :classifier do
  desc "Export CategoryCentroids::EXAMPLES to examples.json (sets version hash)"
  task :export_examples do
    on roles(:web) do
      within release_path do
        with rails_env: fetch(:rails_env) do
          execute :bundle, "exec", "rake", "assistant:export_centroid_examples"
        end
      end
    end
  end

  desc "Build centroids.e5small.json from examples.json (bin/build-fe-centroids.mjs)"
  task :build_centroids do
    on roles(:web) do
      within release_path do
        execute :pnpm, "build:centroids"
      end
    end
  end

  desc "Re-calibrate category thresholds and write them into centroids.e5small.json"
  task :calibrate do
    on roles(:web) do
      within release_path do
        execute :pnpm, "calibrate:classifier", "--write"
      end
    end
  end

  desc "Provision public/models + public/ort (run once per environment or after model upgrade)"
  task :fetch_model do
    on roles(:web) do
      within release_path do
        execute :pnpm, "fetch:model"
      end
    end
  end
end
