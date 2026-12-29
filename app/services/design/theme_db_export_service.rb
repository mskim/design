module Design
  class ThemeDbExportService
    def self.themes_dir
      Design.themes_dir
    end

    # Map namespaced to non-namespaced for SQLite compatibility with PdfGenerationService
    STYLEABLE_TYPE_MAP = {
      "Design::Theme" => "Theme",
      "Design::PaperSize" => "PaperSize",
      "Design::DocumentDesign" => "DocumentDesign"
    }.freeze

    def initialize(theme)
      @theme = theme
    end

    # Written to a temp file beside the .db and renamed into place, so readers never see a
    # half-written file and a failed export leaves the previous .db as it was.
    def export!
      FileUtils.mkdir_p(export_dir)
      db_path = @theme.db_path
      tmp_path = "#{db_path}.#{Process.pid}.#{SecureRandom.hex(4)}.tmp"

      begin
        db = SQLite3::Database.new(tmp_path)
        create_tables(db)
        insert_theme(db)
        insert_base_styles(db)
        insert_paper_sizes_and_designs(db)
        insert_table_styles(db)
        db.close
        File.rename(tmp_path, db_path)
      ensure
        db&.close unless db&.closed?
        FileUtils.rm_f(tmp_path)
      end

      db_path
    end

    def export_dir
      @theme.export_dir
    end

    private

    def create_tables(db)
      db.execute_batch(<<~SQL)
        CREATE TABLE themes (
          id INTEGER PRIMARY KEY, name TEXT NOT NULL, locale TEXT NOT NULL,
          base_body_font TEXT, base_body_font_size REAL, base_heading_font TEXT,
          description TEXT, created_at DATETIME, updated_at DATETIME,
          -- default_table_style: the table style a book's tables take unless picked (stage 2a Task 9b).
          default_table_style TEXT
        );
        CREATE TABLE paper_sizes (
          id INTEGER PRIMARY KEY, theme_id INTEGER NOT NULL REFERENCES themes(id),
          size_name TEXT NOT NULL, local_name TEXT,
          width_mm REAL NOT NULL, height_mm REAL NOT NULL,
          left_margin_mm REAL DEFAULT 0, top_margin_mm REAL DEFAULT 0,
          right_margin_mm REAL DEFAULT 0, bottom_margin_mm REAL DEFAULT 0,
          binding_margin_mm REAL DEFAULT 0, body_line_count INTEGER DEFAULT 23,
          toc_page_count INTEGER, created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE document_designs (
          id INTEGER PRIMARY KEY, paper_size_id INTEGER NOT NULL REFERENCES paper_sizes(id),
          doc_type TEXT NOT NULL, heading_height_in_lines INTEGER DEFAULT 6,
          heading_v_align TEXT DEFAULT 'center', toc_v_align TEXT DEFAULT 'bottom', toc_part_indent REAL,
          column_count INTEGER DEFAULT 1,
          gutter REAL DEFAULT 10.0, has_header BOOLEAN DEFAULT 0, has_footer BOOLEAN DEFAULT 0,
          header_left_content_string TEXT, header_right_content_string TEXT,
          footer_left_content_string TEXT, footer_right_content_string TEXT,
          header_left_y_offset REAL, header_right_y_offset REAL,
          footer_left_y_offset REAL, footer_right_y_offset REAL,
          show_header_footer_on_first_page BOOLEAN DEFAULT 0,
          heading_bg_type TEXT, heading_bg_color TEXT, page_bg_color TEXT,
          text_box_anchor_position TEXT, text_box_grid_width INTEGER, text_box_grid_height INTEGER,
          v_alignment TEXT, body_line_count INTEGER,
          cover_type TEXT, footnote_char TEXT, footnote_range TEXT, footnote_type TEXT,
          has_document_cover BOOLEAN DEFAULT 0,
          heading_bg_gradient_angle REAL, heading_bg_gradient_start TEXT, heading_bg_gradient_end TEXT,
          image_opacity INTEGER DEFAULT 100, logo_width REAL, logo_height REAL, logo_position TEXT, logo_offset REAL DEFAULT 0,
          -- photo_anchor is reading order (1-3 top … 7-9 bottom): 2 is top centre, which keeps a
          -- portrait photo's head in view. See the D4 migration, which swapped every stored value.
          photo_grid_width INTEGER DEFAULT 3, photo_grid_height INTEGER DEFAULT 2, photo_anchor INTEGER DEFAULT 2,
          photo_fit TEXT DEFAULT 'cover', photo_border_width REAL DEFAULT 0.3, photo_border_color TEXT DEFAULT '#000000',
          page_type TEXT,
          -- start_on_right: the type opens on a right-hand page (book_write C3d2).
          start_on_right BOOLEAN DEFAULT 0,
          -- chapter_number_format: the chapter's 장 번호 label, e.g. '제 {n} 장'; NULL prints none (book_write C3d3).
          chapter_number_format TEXT,
          -- back_wing_*: the back flap's promoted books — the image's width as a % of the flap's text
          -- width, its height ÷ width, the gap under each book in pt (book_write C3f2). Today's values by default.
          back_wing_image_width_percent INTEGER DEFAULT 20, back_wing_image_ratio REAL DEFAULT 1.4, back_wing_item_gap REAL DEFAULT 10,
          -- page_bg_*: how the page type's full-page background picture shows (Images B). The .db holds no pictures.
          page_bg_pages TEXT DEFAULT 'opening', page_bg_fit TEXT DEFAULT 'fill', page_bg_opacity INTEGER DEFAULT 100,
          created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE paragraph_styles (
          id INTEGER PRIMARY KEY, styleable_type TEXT NOT NULL, styleable_id INTEGER NOT NULL,
          name TEXT NOT NULL, korean_name TEXT, font TEXT, font_size REAL,
          text_color TEXT, text_align TEXT, tracking REAL, space_width REAL, scale REAL,
          first_line_indent REAL, text_line_spacing REAL,
          space_before REAL, space_after REAL,
          space_before_in_lines REAL, space_after_in_lines REAL,
          left_indent REAL, right_indent REAL,
          bold_font TEXT, bold_text_color TEXT, emphasis_color TEXT, emphasis_font TEXT,
          fill_type TEXT, fill_color TEXT, fill_ending_color TEXT, fill_gradient_direction TEXT,
          border_top_thickness REAL, border_right_thickness REAL, border_bottom_thickness REAL, border_left_thickness REAL,
          border_top_color TEXT, border_right_color TEXT, border_bottom_color TEXT, border_left_color TEXT,
          corner_top_left TEXT, corner_top_right TEXT, corner_bottom_right TEXT, corner_bottom_left TEXT,
          padding_top REAL, padding_bottom REAL,
          dropcap TEXT,
          vertical_align TEXT,
          created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE table_styles (
          id INTEGER PRIMARY KEY,
          theme_id INTEGER NOT NULL REFERENCES themes(id),
          name TEXT NOT NULL,
          border_width REAL, border_color TEXT, border_style TEXT,
          header_background TEXT, alternate_row_background TEXT,
          header_text_color TEXT, body_text_color TEXT,
          cell_padding REAL, outer_border_width REAL,
          header_separator_width REAL, header_font_weight TEXT,
          doc_type TEXT,
          created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE heading_elements (
          id INTEGER PRIMARY KEY, document_design_id INTEGER NOT NULL REFERENCES document_designs(id),
          element_type TEXT NOT NULL, style_name TEXT, position INTEGER,
          created_at DATETIME, updated_at DATETIME
        );
      SQL
    end

    def insert_theme(db)
      db.execute(
        "INSERT INTO themes VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        [ @theme.id, @theme.name, @theme.locale, @theme.base_body_font,
          f(@theme.base_body_font_size), @theme.base_heading_font, @theme.description,
          @theme.created_at&.iso8601, @theme.updated_at&.iso8601,
          (@theme.default_table_style if Design::Theme.default_table_style_column?) ]
      )
    end

    def insert_base_styles(db)
      @theme.base_paragraph_styles.each { |style| insert_style(db, style) }
    end

    def insert_paper_sizes_and_designs(db)
      @theme.paper_sizes.each do |ps|
        db.execute(
          "INSERT INTO paper_sizes VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
          [ ps.id, ps.theme_id, ps.size_name, ps.local_name,
            f(ps.width_mm), f(ps.height_mm), f(ps.left_margin_mm), f(ps.top_margin_mm),
            f(ps.right_margin_mm), f(ps.bottom_margin_mm), f(ps.binding_margin_mm),
            ps.body_line_count, ps.toc_page_count,
            ps.created_at&.iso8601, ps.updated_at&.iso8601 ]
        )

        ps.document_designs.each do |dd|
          db.execute(<<~SQL, document_design_values(dd))
            INSERT INTO document_designs (
              id, paper_size_id, doc_type,
              heading_height_in_lines, heading_v_align, toc_v_align, toc_part_indent,
              column_count, gutter,
              has_header, has_footer,
              header_left_content_string, header_right_content_string,
              footer_left_content_string, footer_right_content_string,
              header_left_y_offset, header_right_y_offset,
              footer_left_y_offset, footer_right_y_offset,
              show_header_footer_on_first_page,
              heading_bg_type, heading_bg_color, page_bg_color,
              text_box_anchor_position, text_box_grid_width, text_box_grid_height,
              v_alignment, body_line_count,
              cover_type, footnote_char, footnote_range, footnote_type,
              has_document_cover,
              heading_bg_gradient_angle, heading_bg_gradient_start, heading_bg_gradient_end,
              image_opacity, logo_width, logo_height, logo_position, logo_offset,
              photo_grid_width, photo_grid_height, photo_anchor, photo_fit, photo_border_width, photo_border_color,
              page_type, start_on_right, chapter_number_format,
              back_wing_image_width_percent, back_wing_image_ratio, back_wing_item_gap,
              page_bg_pages, page_bg_fit, page_bg_opacity,
              created_at, updated_at
            ) VALUES (#{Array.new(58, "?").join(", ")})
          SQL

          dd.paragraph_styles.each { |style| insert_style(db, style) }

          dd.heading_elements.each do |he|
            db.execute(
              "INSERT INTO heading_elements VALUES (?, ?, ?, ?, ?, ?, ?)",
              [ he.id, he.document_design_id, he.element_type, he.style_name,
                he.position, he.created_at&.iso8601, he.updated_at&.iso8601 ]
            )
          end
        end
      end
    end

    def document_design_values(dd)
      [ dd.id, dd.paper_size_id, dd.doc_type,
        dd.heading_height_in_lines, dd.heading_v_align, dd.toc_v_align, (f(dd.toc_part_indent) if dd.has_attribute?(:toc_part_indent)),
        dd.column_count, f(dd.gutter),
        dd.has_header ? 1 : 0, dd.has_footer ? 1 : 0,
        dd.header_left_content_string, dd.header_right_content_string,
        dd.footer_left_content_string, dd.footer_right_content_string,
        f(dd.header_left_y_offset), f(dd.header_right_y_offset),
        f(dd.footer_left_y_offset), f(dd.footer_right_y_offset),
        dd.show_header_footer_on_first_page ? 1 : 0,
        dd.heading_bg_type, dd.heading_bg_color, dd.page_bg_color,
        dd.text_box_anchor_position, dd.text_box_grid_width, dd.text_box_grid_height,
        dd.v_alignment, dd.body_line_count,
        dd.cover_type, dd.footnote_char, dd.footnote_range, dd.footnote_type,
        dd.has_document_cover ? 1 : 0,
        f(dd.heading_bg_gradient_angle), dd.heading_bg_gradient_start, dd.heading_bg_gradient_end,
        dd.image_opacity, f(dd.logo_width), f(dd.logo_height), dd.logo_position, f(dd.logo_offset),
        dd.photo_grid_width, dd.photo_grid_height, dd.photo_anchor, dd.photo_fit, f(dd.photo_border_width), dd.photo_border_color,
        dd.page_type,
        # Read only where the host has the columns (book_write migrates them; book_design, or book_write
        # mid-boot before the column migration has run, may not yet).
        dd.has_attribute?(:start_on_right) && dd.start_on_right ? 1 : 0,
        (dd.chapter_number_format.presence if dd.has_attribute?(:chapter_number_format)),
        (dd.back_wing_image_width_percent if dd.has_attribute?(:back_wing_image_width_percent)),
        (f(dd.back_wing_image_ratio) if dd.has_attribute?(:back_wing_image_ratio)),
        (f(dd.back_wing_item_gap) if dd.has_attribute?(:back_wing_item_gap)),
        (dd.page_bg_pages if dd.has_attribute?(:page_bg_pages)),
        (dd.page_bg_fit if dd.has_attribute?(:page_bg_fit)),
        (dd.page_bg_opacity if dd.has_attribute?(:page_bg_opacity)),
        dd.created_at&.iso8601, dd.updated_at&.iso8601 ]
    end

    def insert_style(db, style)
      styleable_type = STYLEABLE_TYPE_MAP.fetch(style.styleable_type, style.styleable_type)

      values = [ style.id, styleable_type, style.styleable_id,
        style.name, style.korean_name, style.font, f(style.font_size),
        style.text_color, style.text_align, f(style.tracking), f(style.space_width),
        f(style.scale), f(style.first_line_indent), f(style.text_line_spacing),
        f(style.space_before), f(style.space_after),
        f(style.space_before_in_lines), f(style.space_after_in_lines),
        f(style.left_indent), f(style.right_indent),
        style.bold_font, style.bold_text_color, style.emphasis_color, style.emphasis_font,
        style.fill_type, style.fill_color, style.fill_ending_color, style.fill_gradient_direction,
        *Design::ParagraphStyle::BORDER_THICKNESS_FIELDS.map { |f| f(style[f]) },
        *Design::ParagraphStyle::BORDER_COLOR_FIELDS.map { |f| style[f] },
        *Design::ParagraphStyle::CORNER_FIELDS.map { |f| style[f] },
        f(style.padding_top), f(style.padding_bottom),
        style.dropcap&.to_json,
        style.vertical_align,
        style.created_at&.iso8601, style.updated_at&.iso8601 ]
      db.execute("INSERT INTO paragraph_styles VALUES (#{([ '?' ] * values.size).join(', ')})", values)
    end

    def insert_table_styles(db)
      sql = <<~SQL
        INSERT INTO table_styles (
          id, theme_id, name, border_width, border_color, border_style,
          header_background, alternate_row_background,
          header_text_color, body_text_color,
          cell_padding, outer_border_width, header_separator_width,
          header_font_weight, doc_type, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      SQL

      # Every row: the defaults (doc_type NULL) and any document type's own.
      @theme.table_styles.each do |ts|
        db.execute(sql,
          [ ts.id, ts.theme_id, ts.name,
            f(ts.border_width), ts.border_color, ts.border_style,
            ts.header_background, ts.alternate_row_background,
            ts.header_text_color, ts.body_text_color,
            f(ts.cell_padding), f(ts.outer_border_width), f(ts.header_separator_width),
            ts.header_font_weight, (ts.doc_type if ts.has_attribute?(:doc_type)),
            ts.created_at&.iso8601, ts.updated_at&.iso8601 ]
        )
      end
    end

    def f(val)
      val&.to_f
    end
  end
end
