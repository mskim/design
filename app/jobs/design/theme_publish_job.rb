module Design
  # Publish (ThemePublisher) in the background: laying the samples out takes a while.
  class ThemePublishJob < Design::ApplicationJob
    queue_as :default
    discard_on ActiveJob::DeserializationError

    def perform(theme)
      Design::ThemePublisher.new(theme).publish!
    rescue StandardError => e
      Rails.logger.error("[Design] publish of theme #{theme.id} failed: #{e.class}: #{e.message}")
      return if theme.reload.published? # D2: final, whatever failed after the publish

      theme.update_columns(check_result: (theme.check_result || {}).merge("publishing" => false, "publish_error" => e.message))
    end
  end
end
