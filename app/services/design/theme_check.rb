require "designcraft_rb"

module Design
  # Spec 2026-12-19 §6 "Check": the draft written as design.yml and validated, resolved at every
  # offered size (Resolver.offered_sizes) and materialized, each size's samples laid out
  # (`layout`, ThemeCheck::Layout by default: designcraft-cli with preflight). The result is what
  # Publish requires: no errors, and a design_sha256 that still matches the draft. Errors block
  # publishing; warnings don't.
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

      # The SHA-256 of the design.yml the draft writes now; nil when it can't be written.
      def design_sha256(theme)
        BD::DesignFile.sha256(BookDesignFile::DesignWriter.new(theme).to_yaml)
      rescue BD::DesignFile::Invalid, ArgumentError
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
      design = written_design or return result
      @sha = BD::DesignFile.sha256(design.to_yaml)
      @warnings.concat(design.warnings)
      @errors << t("no_book_types") if @theme.book_types.blank?
      @errors << t("no_chapter") unless design.doc_types.key?("chapter")
      (BookDesignFile::Exporter::DOC_TYPES - design.doc_types.keys).each { @warnings << "#{it}: #{t('no_design')}" }
      check_fonts(design)
      @sizes = BD::Resolver.offered_sizes(design)
      materializers = @sizes.to_h { [ it, materialize(design, it) ] }.compact
      @grid = materializers.empty? ? {} : @layout.call(materializers)
      @grid.each { |size, types| types.each { |type, cell| collect(size, type, cell) } }
      result
    end

    private

    def t(key, **) = I18n.t("design.publishing.check.#{key}", **)

    def written_design
      BookDesignFile::DesignWriter.new(@theme).design
    rescue BD::DesignFile::Invalid => e
      @errors.concat(e.problems)
      nil
    rescue ArgumentError => e # no paper size
      @errors << e.message
      nil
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

    def materialize(design, size)
      resolved = BD::Resolver.new(design, size: size).call
      materializer = BookDesignFile::Materializer.new(resolved, name: @theme.name, locale: @theme.locale)
      (materializer.warnings - design.warnings).each { @warnings << "#{size}: #{it}" }
      materializer
    rescue BD::Error => e
      @errors << "#{size}: #{e.message}"
      nil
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
