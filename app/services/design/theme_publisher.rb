require "designcraft_rb"

module Design
  # Spec 2026-12-19 §6 "Publish": a draft whose last check was clean and still describes it (the
  # check's design_sha256 equals the design.yml the draft writes now) becomes a published design:
  # the v6 file at Theme#published_path, design_sha256 and published_at stamped, the theme final
  # (Theme#published?). The file is written first (laying out takes a while), then, under the
  # theme's row lock, the rows are hashed again: D2 wants the file, its design_sha256 and the rows
  # to agree, so a change made meanwhile (checked or not) is refused. The stamp is written before
  # the file is linked into place, so a failing stamp leaves no file and a failing link (a file of
  # that name appeared, or the folder holds no hard links) rolls the stamp back; a commit that
  # fails after the link removes the file again.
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
      return name_taken if File.exist?(@theme.published_path)

      nil
    end

    def publishable?(sha = self.class.design_sha256(@theme)) = refusal(sha).nil?

    def publish!
      design, sha = writable # the bytes Check hashed (design_sha256)
      refuse!(refusal(sha))
      published_at = Time.current
      # The work folder sits inside the destination, so placing the file is a same-filesystem
      # link. It is a dot-folder: anything listing published_dir (Download) must skip dot entries.
      FileUtils.mkdir_p(Design.published_dir)
      linked = false
      Dir.mktmpdir(".publish-", Design.published_dir) do |tmp|
        written = write(tmp, design, published_at)
        @theme.with_lock do
          refuse!(t(:changed)) unless self.class.design_sha256(@theme) == sha # the rows, now
          refuse!(refusal(sha))
          # The panel's "publishing" flag goes with the publish: a published design is final, so
          # it could not be cleared afterwards (and the page would keep reloading itself).
          @theme.update!(state: "published", published_at: published_at, design_sha256: sha,
                         check_result: (@theme.check_result || {}).except("publishing", "publish_error", "queued_at"))
          link(written)
          linked = true
        end
      end
      @theme.published_path
    rescue StandardError
      unlink_orphan if linked
      raise
    end

    private

    def t(key, **) = I18n.t("design.publishing.refusal.#{key}", **)

    # The file, written to `dir`. A picture whose file went missing, or turned out to lie, since the
    # check is refused with Check's own words for it.
    def write(dir, design, published_at)
      @writer.call(@theme, dir, design, published_at)
    rescue BookDesignFile::Pictures::Broken => e
      raise NotPublishable, Design::ThemeCheck.picture_errors(e).join("; ")
    end

    # The draft written as Check hashed it: [design, sha]. [nil, nil] when it can't be written now
    # (a picture that can't be read, no paper size): refusal then says it changed.
    def writable
      Design::ThemeCheck.written(@theme)
    rescue BookDesignFile::DesignWriter::Unwritable, DesignCraftRb::BookDesign::DesignFile::Invalid
      [ nil, nil ]
    end

    # The published design whose file has this theme's name, named with its owner (a handful of
    # themes: no column to query by); the generic refusal when no row holds it.
    def name_taken
      holder = Design::Theme.where(state: "published").where.not(id: @theme.id).find { it.file_basename == @theme.file_basename }
      return t(:file_exists) unless holder

      t(:file_taken, name: holder.name, owner: owner_of(holder))
    end

    def owner_of(theme)
      return t(:system_owner) if theme.system?

      user = theme.user
      user.try(:name).presence || user.try(:email_address).presence || "##{theme.user_id}"
    end

    # Never replaces a file: a file of the name that appeared meanwhile is the name refusal, and
    # a folder that can't hold a hard link refuses too; either rolls the stamp back.
    def link(written)
      File.link(written, @theme.published_path)
    rescue Errno::EEXIST
      refuse!(name_taken)
    rescue SystemCallError => e
      raise NotPublishable, t(:cannot_link, error: e.message)
    end

    # The link was made but the stamp never committed (the commit failed): the file would be
    # published with no published row, and block the name. Removed unless the row says published.
    def unlink_orphan
      File.unlink(@theme.published_path) unless Design::Theme.find(@theme.id).published?
    rescue SystemCallError, ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[Design] could not remove #{@theme.published_path} after a failed publish: #{e.message}")
    end

    def refuse!(reason) = reason && raise(NotPublishable, reason)
  end
end
