module Design
  class ThemePublicationsController < Design::ApplicationController
    before_action :set_theme
    before_action :ensure_theme_editable

    def create
      reason = Design::ThemePublisher.new(@theme).refusal
      return redirect_to(theme_path(@theme), alert: reason) if reason

      @theme.update!(check_result: @theme.check_result.merge("publishing" => true, "publish_error" => nil))
      Design::ThemePublishJob.perform_later(@theme)
      redirect_to theme_path(@theme), notice: t("design.publishing.publish_queued")
    end
  end
end
