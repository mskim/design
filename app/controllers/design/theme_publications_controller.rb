module Design
  class ThemePublicationsController < Design::ApplicationController
    before_action :set_theme
    before_action :ensure_theme_editable

    def create
      reason = t("design.publishing.publish_in_flight") if @theme.publish_running?
      reason ||= Design::ThemePublisher.new(@theme).refusal
      return redirect_to(theme_path(@theme), alert: reason) if reason

      @theme.update_columns(check_result: @theme.check_result.merge("publishing" => true, "publish_error" => nil,
                                                                    "queued_at" => Time.current.iso8601))
      Design::ThemePublishJob.perform_later(@theme)
      redirect_to theme_path(@theme), notice: t("design.publishing.publish_queued")
    end
  end
end
