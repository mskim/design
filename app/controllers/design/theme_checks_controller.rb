module Design
  class ThemeChecksController < Design::ApplicationController
    before_action :set_theme
    before_action :ensure_theme_editable # a published design is final

    def create
      # Replaces the result wholesale (a stuck publish's flag goes with it), around validations:
      # a theme made invalid elsewhere can still be checked, and Check will say what's wrong.
      @theme.update_columns(check_result: { "status" => "queued", "queued_at" => Time.current.iso8601 })
      Design::ThemeCheckJob.perform_later(@theme)
      redirect_to theme_path(@theme), notice: t("design.publishing.check_queued")
    end
  end
end
