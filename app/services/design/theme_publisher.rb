require "designcraft_rb"

module Design
  # Spec 2026-12-19 §6 "Publish": a draft whose last check was clean and still describes it (the
  # check's design_sha256 equals the design.yml the draft writes now) becomes a published design:
  # the v6 file at Theme#published_path, design_sha256 and published_at stamped, the theme final
  # (Theme#published?). The file is written first (laying out takes a while), then checked again
  # and moved into place under the theme's row lock, so a change made meanwhile is refused.
  #
  #   Design::ThemePublisher.new(theme).publish!   # => the published file's path
  class ThemePublisher
    class NotPublishable < StandardError; end

    def self.design_sha256(theme) = Design::ThemeCheck.design_sha256(theme)

    # writer: (theme, dir, design) → the written file's path.
    def initialize(theme, writer: ->(theme, dir, design) { BookDesignFile::Exporter.new(theme).publish!(dir, design: design) })
      @theme = theme
      @writer = writer
    end

    # Why the theme can't be published now, or nil.
    def refusal(sha = self.class.design_sha256(@theme))
      result = @theme.check_result || {}
      return t(:published) if @theme.published?
      return t(:not_checked) unless result["status"] == "checked"
      return t(:check_errors) if Array(result["errors"]).any?
      return t(:changed) unless sha && result["design_sha256"] == sha
      return t(:file_exists) if File.exist?(@theme.published_path)

      nil
    end

    def publishable? = refusal.nil?

    def publish!
      design = BookDesignFile::DesignWriter.new(@theme).design
      sha = DesignCraftRb::BookDesign::DesignFile.sha256(design.to_yaml)
      refuse!(refusal(sha))
      Dir.mktmpdir("publish") do |tmp|
        written = @writer.call(@theme, tmp, design)
        @theme.with_lock do
          refuse!(refusal)
          FileUtils.mkdir_p(File.dirname(@theme.published_path))
          FileUtils.mv(written, @theme.published_path)
          # The panel's "publishing" flag goes with the publish: a published design is final, so
          # it could not be cleared afterwards (and the page would keep reloading itself).
          @theme.update!(state: "published", published_at: Time.current, design_sha256: sha,
                         check_result: (@theme.check_result || {}).except("publishing", "publish_error"))
        end
      end
      @theme.published_path
    end

    private

    def t(key) = I18n.t("design.publishing.refusal.#{key}")

    def refuse!(reason) = reason && raise(NotPublishable, reason)
  end
end
