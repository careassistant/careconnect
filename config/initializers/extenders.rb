Rails.application.config.to_prepare do
  ActiveJob::ConfiguredJob.prepend(ApplicationJob::GoodJobHelper)
  ActiveSupport::Duration.prepend(
    Module.new do
      def strftime(format: "%H:%M")
        Time.at(to_i).utc.strftime(format)
      end
    end
  )
end
