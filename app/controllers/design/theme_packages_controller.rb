module Design
  # Download (spec 2026-12-19 §6): a published design's final file.
  class ThemePackagesController < Design::ApplicationController
    before_action :set_theme

    def show
      path = @theme.published_path
      return head :not_found unless @theme.published? && File.exist?(path)

      send_file path, filename: File.basename(path), type: "application/vnd.book-design+zip", disposition: "attachment"
    end
  end
end
