require "designcraft_rb"

module Design
  # Spec 2026-12-19 §6 "Check": the draft written as design.yml and validated, resolved at every
  # offered size (Resolver.offered_sizes) and materialized, each size's samples laid out
  # (`layout`, ThemeCheck::Layout by default: designcraft-cli with preflight, in the font folder
  # Check was given). The result is what Publish requires: no errors, and a design_sha256 that
  # still matches the draft. Errors block publishing; warnings don't.
  #
  #   Design::ThemeCheck.new(theme).call
  #   # => { "status" => "checked", "design_sha256" => …, "sizes" => [...], "errors" => [...],
  #   #      "warnings" => [...], "grid" => { size => { doc_type => { "pages", "errors", "warnings" } } } }
  class ThemeCheck
    BD = DesignCraftRb::BookDesign

    class << self
      attr_writer :layout

      # The layout a check uses unless given one (tests set a stand-in).
      def layout = @layout || Layout.new

      # The design.yml the draft writes now, parsed back, and its SHA-256: Check validates and
      # hashes, and Publish publishes and stamps, these very bytes. Raises DesignFile::Invalid or
      # DesignWriter::Unwritable (no paper size, or a picture that can't be named).
      def written(theme)
        yaml = BookDesignFile::DesignWriter.new(theme).to_yaml
        [ BD::DesignFile.parse(yaml), BD::DesignFile.sha256(yaml) ]
      end

      # The SHA-256 of the design.yml the draft writes now; nil when it can't be written.
      def design_sha256(theme)
        written(theme).last
      rescue BD::DesignFile::Invalid, BookDesignFile::DesignWriter::Unwritable
        nil
      end

      # A picture's problem as Check reports it: reason "missing" or "unreadable".
      def picture_error(doc_type, key, reason)
        I18n.t("design.publishing.check.image_#{reason}", doc_type: doc_type, image: I18n.t("design.publishing.check.images.#{key}"))
      end

      # A Pictures::Broken's errors: one per picture that carries its reference (its message when
      # none does: the draft changed meanwhile).
      def picture_errors(broken)
        return [ broken.message ] if broken.owners.empty?

        broken.owners.map { |doc_type, key| picture_error(doc_type, key, broken.reason) }
      end
    end

    def initialize(theme, layout: self.class.layout, font_dir: DesignCraftRb.font_dir)
      @theme = theme
      @layout = layout
      @font_dir = font_dir
    end

    def call
      @errors = []
      @warnings = []
      design, @sha = written_design
      return result unless design

      @warnings.concat(design.warnings)
      @errors << t("no_book_types") if @theme.book_types.blank?
      check_book_types
      @errors << t("no_chapter") unless design.doc_types.key?("chapter")
      # A missing chapter is the error above, not also a warning.
      (BookDesignFile::Exporter::DOC_TYPES - design.doc_types.keys - %w[chapter]).each { @warnings << "#{it}: #{t('no_design')}" }
      check_fonts(design)
      @sizes = BD::Resolver.offered_sizes(design)
      return result if pictures_broken?

      materializers = @sizes.to_h { [ it, materialize(design, it) ] }.compact
      @warnings.concat(Resolution.warnings(materializers))
      @grid = materializers.empty? ? {} : @layout.call(materializers, font_dir: @font_dir)
      @grid.each { |size, types| types.each { |type, cell| collect(size, type, cell) } }
      result
    end

    private

    def t(key, **) = I18n.t("design.publishing.check.#{key}", **)

    def written_design
      self.class.written(@theme)
    rescue BD::DesignFile::Invalid => e
      @errors.concat(e.problems)
      nil
    rescue BookDesignFile::Pictures::Unreadable => e
      # Spec 2026-12-21 §6: a picture Check can't read, or none of the four formats, is an error;
      # the pictures that can be named are checked too, so one run reports every picture problem.
      report_pictures(e.problems)
      pictures_broken?
      nil
    rescue BookDesignFile::DesignWriter::Unwritable => e
      @errors << e.message
      nil
    end

    def picture_error(...) = self.class.picture_error(...)

    # Pictures that can't be named ([[doc_type, key, reason]]), each an error.
    def report_pictures(problems)
      problems.each { |doc_type, key, reason| @errors << picture_error(doc_type, key, reason) }
    end

    # The book types are validated only when they change: a size changed (or imported, or
    # copied) under them can leave some that misfit the page.
    def check_book_types
      misfit = @theme.book_type_misfits
      @errors << I18n.t("design.publishing.book_types_misfit", types: misfit.join(", "), size: @theme.size_key) if misfit.any?
    end

    # A font is a file in the font folder named after it (DesignCraft's font names). A missing
    # one is a warning: the file names fonts, never embeds them (D5), and layout falls back
    # (§5.3); en/ja/zh designs name system fonts the folder doesn't hold. What the layout itself
    # reports about fonts comes through the preflight grid with the engine's own severity.
    def check_fonts(design)
      return @warnings << t("no_font_folder") unless @font_dir

      present = Dir[File.join(@font_dir, "*.{ttf,otf,ttc,otc,TTF,OTF,TTC,OTC}")].map { File.basename(it, ".*") }
      (design.fonts - present).each { @warnings << t("missing_font", font: it) }
    end

    # Every picture's file, checked once (it is the same at every size) against its own blob:
    # each one that is gone or lying is an error naming its design, all at once, and nothing is
    # laid out around it.
    def pictures_broken?
      before = @errors.size
      owners.each do |ref, dd, key|
        reason = BookDesignFile::Pictures.fault(dd.public_send(key).blob, ref)
        @errors << picture_error(dd.doc_type, key, reason) if reason
      end
      @errors.size > before
    end

    def materialize(design, size)
      resolved = BD::Resolver.new(design, size: size).call
      materializer = BookDesignFile::Materializer.new(resolved, name: @theme.name, locale: @theme.locale, images: pictures)
      (materializer.warnings - design.warnings).each { @warnings << "#{size}: #{it}" }
      materializer
    rescue BookDesignFile::Pictures::Broken => e
      # Only a race (pictures_broken? checked every file): reported once per picture (the errors are uniq'd).
      @errors.concat(self.class.picture_errors(e))
      nil
    rescue BookDesignFile::Pictures::Unreadable => e
      # Only a race too: a picture that turned unnameable after owners named it.
      report_pictures(e.problems)
      nil
    rescue BD::Error, BookDesignFile::Error, BookDesignFile::DesignWriter::Unwritable => e
      @errors << "#{size}: #{e.message}"
      nil
    end

    # The draft's image source. A picture that can't be named raises Unreadable here; one whose
    # file is gone, or whose bytes are not the ones its reference says, raises Pictures::Broken
    # when the designs are built (materialize's `warnings` builds them). pictures_broken? finds
    # both first; materialize reports them in a race: Check never crashes on one.
    def pictures
      @pictures ||= BookDesignFile::Pictures.source(designs)
    end

    def designs
      @designs ||= @theme.default_paper_size ? BookDesignFile::Pictures.designs_of(@theme.default_paper_size) : []
    end

    # [[ref, dd, key]] of the pictures that can be named, as the draft names them now (a lying
    # blob's cache is dropped once found out, so this is read before any file is checked). One that
    # can't be named is an error: written_design reports it, or, in a race, it is reported here.
    def owners
      @owners ||= begin
        problems = []
        found = BookDesignFile::Pictures.refs(designs, problems: problems)
        report_pictures(problems)
        found.flat_map { |dd, refs| refs.map { |key, ref| [ ref, dd, key ] } }
      end
    end

    def collect(size, type, cell)
      cell["errors"].each { @errors << "#{size} #{type}: #{it}" }
      cell["warnings"].each { @warnings << "#{size} #{type}: #{it}" }
      @warnings << "#{size} #{type}: #{t('no_pages')}" if cell["pages"].to_i.zero?
    end

    def result
      { "status" => "checked", "design_sha256" => @sha, "sizes" => @sizes || [], "errors" => @errors.uniq,
        "warnings" => @warnings.uniq, "grid" => @grid || {} }
    end
  end
end
