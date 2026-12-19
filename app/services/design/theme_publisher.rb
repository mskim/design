require "designcraft_rb"

module Design
  # Spec 2026-12-19 §6 "Publish": a draft whose last check was clean and still describes it (the
  # check's design_sha256 equals the design.yml the draft writes now) becomes a published design:
  # the v6 file at Theme#published_path, design_sha256 and published_at stamped, the theme final
  # (Theme#published?). The file is written first (laying out takes a while), then, under the
  # theme's row lock, the rows are hashed again: D2 wants the file, its design_sha256 and the rows
  # to agree, so a change made meanwhile (checked or not) is refused. The stamp is written before
  # the file is linked into place, so a failing stamp leaves no file and a failing link (a file of
  # that name appeared) rolls the stamp back.
  #
  #   Design::ThemePublisher.new(theme).publish!   # => the published file's path
  class ThemePublisher
    class NotPublishable < StandardError; end

    def self.design_sha256(theme) = Design::ThemeCheck.design_sha256(theme)

    # writer: (theme, dir, design, published_at) → the written file's path.
    def initialize(theme, writer: ->(theme, dir, design, published_at) { BookDesignFile::Exporter.new(theme).publish!(dir, design:, published_at:) })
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

    def publishable?(sha = self.class.design_sha256(@theme)) = refusal(sha).nil?

    def publish!
      design, sha = Design::ThemeCheck.written(@theme) # the bytes Check hashed (design_sha256)
      refuse!(refusal(sha))
      published_at = Time.current
      # The work folder sits inside the destination, so placing the file is a same-filesystem
      # link. It is a dot-folder: anything listing published_dir (Download) must skip dot entries.
      FileUtils.mkdir_p(Design.published_dir)
      Dir.mktmpdir(".publish-", Design.published_dir) do |tmp|
        written = @writer.call(@theme, tmp, design, published_at)
        @theme.with_lock do
          refuse!(t(:changed)) unless self.class.design_sha256(@theme) == sha # the rows, now
          refuse!(refusal(sha))
          # The panel's "publishing" flag goes with the publish: a published design is final, so
          # it could not be cleared afterwards (and the page would keep reloading itself).
          @theme.update!(state: "published", published_at: published_at, design_sha256: sha,
                         check_result: (@theme.check_result || {}).except("publishing", "publish_error", "queued_at"))
          File.link(written, @theme.published_path) # never replaces a file: EEXIST rolls the stamp back
        end
      end
      @theme.published_path
    end

    private

    def t(key) = I18n.t("design.publishing.refusal.#{key}")

    def refuse!(reason) = reason && raise(NotPublishable, reason)
  end
end
