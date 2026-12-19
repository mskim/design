module Design
  # Runs Check (spec 2026-12-19 §6) and stores its result on the theme: check_result's status
  # goes queued (the controller) → checking → checked, or failed with the error.
  class ThemeCheckJob < Design::ApplicationJob
    queue_as :default
    discard_on ActiveJob::DeserializationError

    def perform(theme)
      theme.update!(check_result: { "status" => "checking" })
      theme.update!(check_result: Design::ThemeCheck.new(theme).call, checked_at: Time.current)
    rescue StandardError => e
      Rails.logger.error("[Design] check of theme #{theme.id} failed: #{e.class}: #{e.message}")
      theme.update_columns(check_result: { "status" => "failed", "error" => "#{e.class}: #{e.message}" })
    end
  end
end
