module Design
  # Runs Check (spec 2026-12-19 §6) and stores its result on the theme: check_result's status
  # goes queued (the controller) → checking → checked, or failed with the error. The writes skip
  # validations (a theme made invalid elsewhere is still checked) and never touch a design that
  # was published meanwhile (D2: it is final).
  class ThemeCheckJob < Design::ApplicationJob
    queue_as :default
    discard_on ActiveJob::DeserializationError

    def perform(theme)
      record(theme, { "status" => "checking", "queued_at" => theme.check_result&.dig("queued_at") })
      result = Design::ThemeCheck.new(theme).call
      record(theme, result, checked_at: Time.current)
    rescue StandardError => e
      Rails.logger.error("[Design] check of theme #{theme.id} failed: #{e.class}: #{e.message}")
      record(theme, { "status" => "failed", "error" => "#{e.class}: #{e.message}" })
    end

    private

    def record(theme, result, **columns)
      theme.with_lock do
        next if theme.published?

        theme.update_columns(check_result: result, **columns)
      end
    end
  end
end
