module Design
  module BookDesignFile
    # A theme as design.yml (spec 2026-12-19 §4.2), written from the rows as they are stored: its
    # one paper size is the default size; theme-level rows → styles, each doc type's rows →
    # doc_types.<type>.styles (sparse: non-nil fields only, a row with none kept as {}),
    # DocumentDesign columns that differ from their column default → layout, heading elements in
    # order, table styles (book_write's typed rows under their doc type when the column exists).
    #
    #   Design::BookDesignFile::DesignWriter.new(theme).to_yaml
    #
    # Pictures (a heading image, a page background) are written as their references,
    # images/<sha256>.<ext>, after the layout's columns (spec 2026-12-21 §4.2); Exporter#publish!
    # packs their bytes. Only the given size's rows are written (the default size unless a caller
    # names another), so a legacy theme's other size never contributes a picture. The logo is the
    # book's, never the design's.
    class DesignWriter
      # The draft can't be written as design.yml now: no paper size, or a picture that can't be
      # named (Pictures::Unreadable). Check, Publish, SizedView and SizeOverrides rescue this.
      class Unwritable < ArgumentError; end
      # The theme has no paper size, so no default size to write.
      class NoPaperSize < Unwritable; end

      # The theme's own fields under `theme:`: its base fonts (fonts takes the faces by position)
      # and the table style a book's tables default to.
      THEME_FIELDS = %w[base_body_font base_body_font_size base_heading_font default_table_style].freeze
      MARGINS = { "top" => "top_margin_mm", "bottom" => "bottom_margin_mm", "left" => "left_margin_mm",
                  "right" => "right_margin_mm", "binding" => "binding_margin_mm" }.freeze
      LAYOUT_SKIP = %w[id paper_size_id doc_type created_at updated_at].freeze
      TABLE_SKIP = %w[id theme_id name doc_type created_at updated_at].freeze
      STYLE_COLUMNS = ([ "korean_name" ] + Design::ParagraphStyle::STYLE_FIELDS).freeze
      FONT_FIELDS = %w[font bold_font emphasis_font].freeze
      DEFAULT_BOOK_TYPES = %w[novel essay autobiography].freeze

      # book_types / kind: the theme's unless given; a theme that declares no book types yet
      # (a draft) is written with DEFAULT_BOOK_TYPES (Check reports the missing declaration).
      def initialize(theme, paper_size: nil, book_types: nil, kind: nil)
        @theme = theme
        @paper_size = paper_size || theme.default_paper_size or raise NoPaperSize, "#{theme.name} has no paper size"
        @book_types = book_types || theme.book_types.presence || DEFAULT_BOOK_TYPES
        @kind = kind || theme.kind
      end

      def to_h
        pictures # named first: a picture that can't be named stops the write (Pictures::Unreadable)
        {
          "kind" => @kind,
          "book_types" => @book_types,
          "default_size" => DesignCraftRb::BookDesign::HouseRules.size_key(@paper_size.width_mm, @paper_size.height_mm),
          "fonts" => fonts,
          "theme" => plain(@theme.attributes.slice(*THEME_FIELDS)),
          "page" => page,
          "styles" => rows(@theme.base_paragraph_styles.order(:id)),
          "table_styles" => table_rows(theme_table_styles),
          "doc_types" => designs.to_h { [ it.doc_type, doc_type(it) ] },
          "size_overrides" => @theme.size_overrides.presence
        }.compact
      end

      def design = DesignCraftRb::BookDesign::DesignFile.new(to_h)

      def to_yaml = design.to_yaml

      private

      def designs
        @designs ||= @paper_size.document_designs.order(:id)
                                .includes(:paragraph_styles, :heading_elements, heading_bg_image_attachment: :blob, page_bg_image_attachment: :blob).to_a
      end

      # Every attached picture's reference ({ dd => { key => ref } }).
      def pictures = @pictures ||= Pictures.refs(designs)

      def page
        out = { "margins" => MARGINS.transform_values { @paper_size[it].to_f }, "body_line_count" => @paper_size.body_line_count }
        out["toc_page_count"] = @paper_size.toc_page_count if @paper_size.toc_page_count
        out
      end

      def doc_type(dd)
        out = {}
        layout = layout(dd)
        out["layout"] = layout if layout.any?
        elements = dd.heading_elements.sort_by(&:position).map { plain("element_type" => it.element_type, "style_name" => it.style_name) }
        out["heading_elements"] = elements if elements.any?
        styles = rows(dd.paragraph_styles.sort_by(&:id))
        out["styles"] = styles if styles.any?
        typed = typed_table_styles(dd.doc_type)
        out["table_styles"] = table_rows(typed) if typed.any?
        out
      end

      # The columns that differ from their defaults, then the pictures' references (heading, page).
      def layout(dd)
        defaults = Design::DocumentDesign.column_defaults
        columns = (Design::DocumentDesign.column_names - LAYOUT_SKIP).each_with_object({}) do |column, out|
          value = dd[column]
          next if same?(value, defaults[column]) # a stored NULL whose column has a default is written as nil

          out[column] = plain_value(value)
        end
        columns.merge(pictures.fetch(dd, {}))
      end

      def same?(value, default)
        return value.to_d == default.to_d if value.is_a?(Numeric) && default.is_a?(Numeric)

        value == default
      end

      def rows(records) = records.to_h { [ it.name, plain(it.attributes.slice(*STYLE_COLUMNS)) ] }

      def table_rows(records) = records.to_h { [ it.name, plain(it.attributes.except(*TABLE_SKIP)) ] }

      def typed? = Design::TableStyle.column_names.include?("doc_type")

      def theme_table_styles = typed? ? @theme.table_styles.where(doc_type: nil).order(:id) : @theme.table_styles.order(:id)

      def typed_table_styles(doc_type) = typed? ? @theme.table_styles.where(doc_type: doc_type).order(:id).to_a : []

      def fonts
        faces = THEME_FIELDS.values_at(0, 2).map { @theme[it] }
        styles = @theme.base_paragraph_styles.to_a + designs.flat_map(&:paragraph_styles)
        (faces + styles.flat_map { |s| FONT_FIELDS.map { s[it] } }).compact.reject(&:blank?).uniq.sort
      end

      # Non-nil values only, as YAML-safe plain values.
      def plain(hash) = hash.compact.transform_values { plain_value(it) }

      def plain_value(value)
        case value
        when BigDecimal then value.to_f
        when Hash then value.deep_stringify_keys
        else value
        end
      end
    end
  end
end
