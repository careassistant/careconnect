# NOTE: basically if a spec file is passed then
# we ouput all logging into $stdout
if ARGV.any?
  SemanticLogger.add_appender(
    io: $stdout,
    level: :info,
    formatter: Rails.application.config.rails_semantic_logger.format
  )
end
