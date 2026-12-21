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

      # The doc types (of any paper size) whose design has an image. design.yml carries none yet,
      # so a design with one can't be published (Check and Publish both refuse).
      def image_doc_types(theme)
        theme.document_designs.includes(heading_bg_image_attachment: :blob)
             .select { it.heading_bg_image.attached? }.map(&:doc_type).uniq
      end

      # The SHA-256 of the design.yml the draft writes now; nil when it can't be written.
      def design_sha256(theme)
        written(theme).last
      rescue BD::DesignFile::Invalid, BookDesignFile::DesignWriter::Unwritable
        nil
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
      check_images
      @sizes = BD::Resolver.offered_sizes(design)
      materializers = @sizes.to_h { [ it, materialize(design, it) ] }.compact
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
    rescue BookDesignFile::DesignWriter::Unwritable => e
      @errors << e.message
      nil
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

    # Images aren't in design.yml yet: publishing would lose them silently.
    def check_images
      self.class.image_doc_types(@theme).each { @errors << t("images_not_yet", doc_type: it) }
    end

    def materialize(design, size)
      resolved = BD::Resolver.new(design, size: size).call
      materializer = BookDesignFile::Materializer.new(resolved, name: @theme.name, locale: @theme.locale, images: pictures)
      (materializer.warnings - design.warnings).each { @warnings << "#{size}: #{it}" }
      materializer
    rescue BD::Error, BookDesignFile::Error, BookDesignFile::DesignWriter::Unwritable => e
      @errors << "#{size}: #{e.message}"
      nil
    end

    # The draft's image source. A picture that can't be named raises Unreadable (an Unwritable)
    # here; one whose file is gone, or whose bytes are not the ones its reference says, raises
    # BookDesignFile::Error naming the reference when the designs are built (materialize's
    # `warnings` builds them). materialize reports both: Check never crashes on one.
    def pictures = @pictures ||= BookDesignFile::Pictures.of(@theme)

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
