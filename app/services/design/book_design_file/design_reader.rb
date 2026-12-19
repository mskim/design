module Design
  module BookDesignFile
    # design.yml (a v6 package's, spec 2026-12-19 §4.2) read back as the rows Exporter#
    # theme_attributes writes, so Loader applies a v6 package as it applies a v5 one's manifest.
    # Rows are full: a style field the file leaves out is nil (it inherits), a layout column it
    # leaves out is the column's default (DesignWriter omits exactly those). At the design's
    # default size; size_overrides stay overrides (#theme_columns). A part a valid design.yml
    # sets to null (`styles:`, `page:`, a doc type with no body) reads as empty.
    class DesignReader
      def initialize(design)
        @design = design
      end

      def theme_attributes
        {
          "theme" => (@design.theme || {}).slice(*DesignWriter::THEME_FIELDS),
          "paragraph_styles" => styles(@design.styles),
          "paper_size" => paper_size,
          "document_designs" => doc_types.map { |type, entry| document_design(type, entry) },
          "table_styles" => table_styles(@design.table_styles) +
                            doc_types.flat_map { |type, entry| table_styles(entry["table_styles"], type) }
        }
      end

      # The theme's own columns.
      def theme_columns
        { "kind" => @design.kind, "book_types" => @design.book_types || [], "size_overrides" => @design.size_overrides || {} }
      end

      # [width, height] in mm, whole where whole.
      def page_size_mm = DesignCraftRb::BookDesign::HouseRules.dimensions(@design.default_size).map { whole(it) }

      private

      def whole(mm) = (mm % 1).zero? ? mm.to_i : mm

      def doc_types = (@design.doc_types || {}).transform_values { it || {} }

      # Named as the Loader names a size (BookDesignFile.size_names).
      def paper_size
        width, height = page_size_mm
        page = @design.page || {}
        margins = page["margins"] || {}
        { **BookDesignFile.size_names(width, height).stringify_keys,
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
          "paragraph_styles" => styles(entry["styles"])
        )
      end

      def styles(rows)
        blank = DesignWriter::STYLE_COLUMNS.index_with(nil)
        (rows || {}).map { |name, fields| blank.merge(fields).merge("name" => name) }
      end

      def table_styles(rows, doc_type = nil)
        (rows || {}).map { |name, fields| fields.merge("name" => name, "doc_type" => doc_type).compact }
      end
    end
  end
end
