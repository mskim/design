module Design
  module BookDesignFile
    # design.yml (a v6 package's, spec 2026-12-19 §4.2) read back as the rows Exporter#
    # theme_attributes writes, so Loader applies a v6 package as it applies a v5 one's manifest.
    # Rows are full: a style field the file leaves out is nil (it inherits), a layout column it
    # leaves out is the column's default (DesignWriter omits exactly those). At the design's
    # default size; size_overrides stay overrides (#theme_columns).
    class DesignReader
      def initialize(design)
        @design = design
      end

      def theme_attributes
        {
          "theme" => @design.theme.slice(*DesignWriter::THEME_FIELDS),
          "paragraph_styles" => styles(@design.styles),
          "paper_size" => paper_size,
          "document_designs" => @design.doc_types.map { |type, entry| document_design(type, entry) },
          "table_styles" => table_styles(@design.table_styles) +
                            @design.doc_types.flat_map { |type, entry| table_styles(entry["table_styles"] || {}, type) }
        }
      end

      # The theme's own columns.
      def theme_columns = { "kind" => @design.kind, "book_types" => @design.book_types, "size_overrides" => @design.size_overrides }

      # [width, height] in mm, whole where whole.
      def page_size_mm = DesignCraftRb::BookDesign::HouseRules.dimensions(@design.default_size).map { whole(it) }

      private

      def whole(mm) = (mm % 1).zero? ? mm.to_i : mm

      def paper_size
        width, height = page_size_mm
        standard = Design::PaperSize::STANDARD_SIZES.find { it[:width_mm] == width && it[:height_mm] == height }
        page = @design.page
        margins = page["margins"] || {}
        { "size_name" => standard&.dig(:size_name) || "#{width}mmx#{height}mm", "local_name" => standard&.dig(:local_name),
          "width_mm" => width, "height_mm" => height,
          "body_line_count" => page["body_line_count"], "toc_page_count" => page["toc_page_count"] }
          .merge(DesignWriter::MARGINS.to_h { |side, column| [ column, margins[side] ] }).compact
      end

      def document_design(type, entry)
        defaults = Design::DocumentDesign.column_defaults
        layout = (Design::DocumentDesign.column_names - DesignWriter::LAYOUT_SKIP).to_h { [ it, defaults[it] ] }
        layout.merge(entry["layout"] || {}).merge(
          "doc_type" => type,
          "heading_elements" => (entry["heading_elements"] || []).each_with_index.map { |element, i| element.merge("position" => i + 1) },
          "paragraph_styles" => styles(entry["styles"] || {})
        )
      end

      def styles(rows)
        blank = DesignWriter::STYLE_COLUMNS.index_with(nil)
        rows.map { |name, fields| blank.merge(fields).merge("name" => name) }
      end

      def table_styles(rows, doc_type = nil)
        rows.map { |name, fields| fields.merge("name" => name, "doc_type" => doc_type).compact }
      end
    end
  end
end
