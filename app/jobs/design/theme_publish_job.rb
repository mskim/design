module Design
  # Publish (ThemePublisher) in the background: laying the samples out takes a while.
  class ThemePublishJob < Design::ApplicationJob
    queue_as :default
    discard_on ActiveJob::DeserializationError

    def perform(theme)
      Design::ThemePublisher.new(theme).publish!
    rescue StandardError => e
      Rails.logger.error("[Design] publish of theme #{theme.id} failed: #{e.class}: #{e.message}")
      theme.update_columns(check_result: (theme.reload.check_result || {}).merge("publishing" => false, "publish_error" => e.message))
    end
  end
end
