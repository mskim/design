module Design
  # "Copy to new draft" (spec 2026-12-19 D2): the way on from a published design. On an authoring
  # host a system design's copy is a system draft (as SizedCopyService owns it); else it is the
  # designer's. A draft is cloned or edited instead: only a published design is copied here.
  class ThemeDraftCopiesController < Design::ApplicationController
    before_action :set_theme

    def create
      return head :not_found unless @theme.published?

      owner = @theme.system? && Design.authoring? ? nil : Design.current_user
      copy = Design::ThemeCloneService.new(@theme, user: owner, name: params[:name].presence || "#{@theme.name} 2").clone
      Design::ThemeDbExportService.new(copy).export!
      redirect_to theme_path(copy), notice: t("design.themes.cloned_notice", name: copy.name)
    end
  end
end
