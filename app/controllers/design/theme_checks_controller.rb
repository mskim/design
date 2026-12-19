module Design
  class ThemeChecksController < Design::ApplicationController
    before_action :set_theme
    before_action :ensure_theme_editable # a published design is final

    def create
      @theme.update!(check_result: { "status" => "queued" })
      Design::ThemeCheckJob.perform_later(@theme)
      redirect_to theme_path(@theme), notice: t("design.publishing.check_queued")
    end
  end
end
