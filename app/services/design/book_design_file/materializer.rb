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
    class Materializer
      THEME_FIELDS = %w[base_body_font base_body_font_size base_heading_font].freeze
      MARGINS = { "top" => :top_margin_mm, "bottom" => :bottom_margin_mm, "left" => :left_margin_mm,
                  "right" => :right_margin_mm, "binding" => :binding_margin_mm }.freeze

      # Answers like a saved design, from the records built here.
      module Built
        attr_accessor :materialized_theme

        def theme = materialized_theme

        def chapter_design = nil
      end

      def initialize(resolved, name:, locale:)
        @resolved = resolved
        @name = name
        @locale = locale
      end

      def theme = build && @theme

      def paper_size = build && @paper_size

      def document_designs = build && @designs.values

      def document_design(doc_type) = build && @designs.fetch(doc_type)

      private

      def build
        return true if @theme

        @theme = Design::Theme.new({ name: @name, locale: @locale }.merge(@resolved.theme.slice(*THEME_FIELDS)))
        @resolved.table_styles.each { |name, fields| @theme.table_styles.build(name: name, **columns(Design::TableStyle, fields)) }
        @paper_size = @theme.paper_sizes.build(paper_size_attributes)
        @paper_size.theme = @theme
        @designs = @resolved.doc_types.to_h { [ it, build_design(it) ] }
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

      def build_design(doc_type)
        dd = @paper_size.document_designs.build(doc_type: doc_type, **columns(Design::DocumentDesign, @resolved.layout(doc_type)))
        dd.paper_size = @paper_size
        dd.extend(Built)
        dd.materialized_theme = @theme
        @resolved.styles(doc_type).each { |name, fields| dd.paragraph_styles.build(name: name, **columns(Design::ParagraphStyle, fields)) }
        @resolved.heading_elements(doc_type).each_with_index do |element, i|
          dd.heading_elements.build(element_type: element["element_type"], style_name: element["style_name"], position: i + 1)
        end
        typed_table_styles(doc_type)
        dd
      end

      # book_write's typed table rows (only where design_table_styles has doc_type).
      def typed_table_styles(doc_type)
        return unless Design::TableStyle.column_names.include?("doc_type")

        (@resolved.table_styles(doc_type).to_a - @resolved.table_styles.to_a).each do |name, fields|
          @theme.table_styles.build(name: name, doc_type: doc_type, **columns(Design::TableStyle, fields))
        end
      end

      # The fields `model` has columns for (an unknown key from a newer file is skipped, not raised).
      def columns(model, fields) = fields.slice(*model.column_names).transform_keys(&:to_sym)
    end
  end
end
