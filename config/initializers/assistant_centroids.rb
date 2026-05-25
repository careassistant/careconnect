# frozen_string_literal: true

Rails.application.config.after_initialize do
  next if Rails.env.test?

  Rails.logger.info("[Assistant] Preloading category centroids…")
  Assistant::CategoryCentroids.preload!
  Rails.logger.info("[Assistant] Category centroids ready.")
end
