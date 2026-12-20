module Design
  module BookDesignFile
    # A resolved design (DesignCraftRb::BookDesign::Resolved) as UNSAVED Design records (spec
    # 2026-12-19 §5.2): a Theme with its base fonts and table styles, its one PaperSize at the
    # resolved size, and a DocumentDesign per doc type whose own paragraph-style rows are the
    # fully resolved styles, with its heading elements. Code written against the records —
    # PreviewService, book_write's writers — lays the size out unchanged. Nothing is saved.
    #
    # A materialized design's styles are already resolved, so it has no chapter layer and its
    # theme no base rows: merged_paragraph_styles is its own rows. Its `theme` is the built theme
    # (a has_one :through can't reach an unsaved owner's theme).
    #
    #   m = Design::BookDesignFile::Materializer.new(resolved, name: theme.name, locale: theme.locale)
    #   Design::PreviewService.new(m.document_design("chapter"), paper_size: m.paper_size)
    #
    # Pictures (spec 2026-12-21 §5): images: is the design's image source (ref -> a file's path).
    # A layout's picture references are taken out before its columns and become the design's
    # picture_path; a reference with no source raises Error when the designs are built.
    #
    # Fields the records have no column for are not applied; each is reported in #warnings (with
    # the resolved design's own warnings), so a typo like `font_sise` is not silent.
    #
    # Preview cache caveat: PreviewService's own dd_<id> cache and fingerprint see nothing of
    # unsaved records (no ids, timestamps or counts), so a materialized design must be rendered
    # with PreviewService's cache_dir: (see Design::SizedView#preview_service: theme, locale,
    # size, doc type and the design.yml sha); without one the constructor refuses it.
    class Materializer
      THEME_FIELDS = DesignWriter::THEME_FIELDS
      MARGINS = { "top" => :top_margin_mm, "bottom" => :bottom_margin_mm, "left" => :left_margin_mm,
                  "right" => :right_margin_mm, "binding" => :binding_margin_mm }.freeze

      # Answers like a saved design, from the records built here.
      module Built
        attr_accessor :materialized_theme, :picture_paths

        def theme = materialized_theme

        def chapter_design = nil

        # The picture's file from the image source (DocumentDesign#picture_path, for unsaved records).
        def picture_path(key) = picture_paths.to_h[key.to_s]
      end

      def initialize(resolved, name:, locale:, images: nil)
        @resolved = resolved
        @dropped = []
        @name = name
        @locale = locale
        @images = images
      end

      def theme = build && @theme

      def paper_size = build && @paper_size

      def document_designs = build && @designs.values

      def document_design(doc_type) = build && @designs.fetch(doc_type)

      # The resolved design's warnings, then each field dropped for want of a column.
      def warnings = build && (@resolved.warnings + @dropped).uniq

      private

      def build
        return true if @designs

        @dropped.clear

        theme = Design::Theme.new({ name: @name, locale: @locale }.merge(@resolved.theme.slice(*Design::Theme.stored_fields(THEME_FIELDS))))
        @resolved.table_styles.each { |name, fields| theme.table_styles.build(name: name, **columns(fields, table_columns, "table_styles.#{name}")) }
        paper_size = theme.paper_sizes.build(paper_size_attributes)
        paper_size.theme = theme
        designs = @resolved.doc_types.to_h { [ it, build_design(it, theme, paper_size) ] }
        @theme, @paper_size, @designs = theme, paper_size, designs # all or nothing: a failed build leaves no half state
        true
      end

      def paper_size_attributes
        house = DesignCraftRb::BookDesign::HouseRules.size(@resolved.size)
        page = @resolved.page
        margins = (page["margins"] || {}).to_h { |side, mm| [ MARGINS.fetch(side), mm ] }
        { size_name: "#{@resolved.size.sub('x', 'mmx')}mm", local_name: house&.local_name || @resolved.size,
          width_mm: @resolved.width_mm, height_mm: @resolved.height_mm,
          body_line_count: page["body_line_count"], toc_page_count: page["toc_page_count"], **margins }.compact
      end

      def build_design(doc_type, theme, paper_size)
        layout = @resolved.layout(doc_type)
        dd = paper_size.document_designs.build(doc_type: doc_type, **columns(layout.except(*Pictures::KEYS), layout_columns, "#{doc_type} layout"))
        dd.paper_size = paper_size
        dd.extend(Built)
        dd.materialized_theme = theme
        dd.picture_paths = layout.slice(*Pictures::KEYS).compact.transform_values { picture_file(it) }
        @resolved.styles(doc_type).each { |name, fields| dd.paragraph_styles.build(name: name, **columns(fields, style_columns, "#{doc_type} styles.#{name}")) }
        @resolved.heading_elements(doc_type).each_with_index do |element, i|
          dd.heading_elements.build(element_type: element["element_type"], style_name: element["style_name"], position: i + 1)
        end
        typed_table_styles(doc_type, theme)
        dd
      end

      # book_write's typed table rows (only where design_table_styles has doc_type).
      def typed_table_styles(doc_type, theme)
        return unless Design::TableStyle.column_names.include?("doc_type")

        (@resolved.table_styles(doc_type).to_a - @resolved.table_styles.to_a).each do |name, fields|
          theme.table_styles.build(name: name, doc_type: doc_type, **columns(fields, table_columns, "#{doc_type} table_styles.#{name}"))
        end
      end

      # Read at use, not at load: they ask the database for its columns.
      def layout_columns = Design::DocumentDesign.column_names - DesignWriter::LAYOUT_SKIP

      def table_columns = Design::TableStyle.column_names - DesignWriter::TABLE_SKIP

      def style_columns = DesignWriter::STYLE_COLUMNS & Design::ParagraphStyle.column_names

      # The image source's file for a reference (spec §5: a reference with no source raises).
      def picture_file(ref)
        raise Error, "#{ref}: a picture with no image source" unless @images

        @images.call(ref)
      end

      # The fields a file may set: `allowed` (the inverse of what DesignWriter writes) that the
      # model has columns for. Linkage and identity keys, and unknown keys from a newer file, are skipped.
      # Dropped keys are noted in @dropped as "<where>: unknown field <key>".
      def columns(fields, allowed, where)
        @dropped.concat((fields.keys - allowed).map { "#{where}: unknown field #{it}" })
        fields.slice(*allowed).transform_keys(&:to_sym)
      end
    end
  end
end
