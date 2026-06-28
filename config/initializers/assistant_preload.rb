# frozen_string_literal: true

# Warm the Assistant ML models so the first job doesn't pay the (slow) model
# load + first-inference cost:
#   - the local embedding model (loaded as a side effect of warming the
#     category centroids), used by CategoryClassifier / DiscourseContinuity;
#   - the local cross-encoder reranker (jina-v2), used by ResponseGate.
#
# The Assistant runs in background jobs (Assistant::ChatAskJob), so preload ONLY
# in the dedicated GoodJob worker process. `GoodJob.cli?` is true exactly when
# the process was booted via the `good_job` executable (prod `:external` mode —
# `bundle exec good_job start`); it is false in the web/puma process, console,
# and rake. In development (`:async`, jobs run inside the web process) and in
# test the models stay lazy and load on first use.
Rails.application.config.after_initialize do
  next unless GoodJob.cli?

  Rails.logger.info("[Assistant] Preloading category centroids…")
  Assistant::CategoryCentroids.preload!
  Rails.logger.info("[Assistant] Category centroids ready.")

  Rails.logger.info("[Assistant] Preloading reranker…")
  Assistant::Reranker.pipeline
  Rails.logger.info("[Assistant] Reranker ready.")
rescue => e
  # Preloading is an optimization — never let a transient model/download error
  # crash worker boot; the lazy path will retry on first use.
  Rails.logger.error("[Assistant] Model preload failed (will lazy-load on first use): #{e.class}: #{e.message}")
end
