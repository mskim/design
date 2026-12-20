require "sqlite3"
require "designcraft_rb"

module Design
  # Spec 2026-12-19 §8 "Conversion": one of book_write's curated theme files (themes/<name>.db,
  # ThemeDbExportService's format) read into a theme in place. The theme keeps its id and name;
  # its rows become the file's 152x225 rows (D12: the other sizes' values came from the old size
  # rules and are dropped; a doc type's body_line_count equal to the page's goes too). As
  # book_write renders the file, its heading styles are separated first
  # (HeadingStyleSeparation.call_db, on a copy). The import then ends as every import does:
  # default styles seeded, doc-type rows compacted, the theme's .db exported. It starts clean: a
  # rules design with no size overrides and no Check run, the file as its source. A published
  # theme is never imported over (D2).
  #
  #   report = Design::CuratedThemeImport.new("themes/classic-ko.db", theme: Design::Theme.find(7)).import!
  #   report.replaced   # the resolved values at 152x225 that differ from the rows replaced
  #                     # (nil: the theme had no valid 152x225 design to compare)
  #   report.rules      # { size => the file's values that the new size rules change }
  #   report.columns_not_imported   # "table.column" the file has and the models lack
  class CuratedThemeImport
    SIZE = "152x225"
    SKIP = %w[id theme_id paper_size_id document_design_id styleable_type styleable_id created_at updated_at].freeze
    THEME_FIELDS = %w[base_body_font base_body_font_size base_heading_font default_table_style description].freeze
    BD = DesignCraftRb::BookDesign

    Report = Data.define(:replaced, :rules, :columns_not_imported, :rules_failure) do
      def initialize(replaced:, rules: {}, columns_not_imported: [], rules_failure: nil) = super

      def to_markdown(title)
        lines = [ "# #{title}: conversion report", "", "## Against the rows replaced (#{SIZE}, resolved)", "" ]
        lines.concat(listed(replaced, none: "No difference.") || [ "The theme had no #{SIZE} design to compare (or its rows were invalid)." ])
        lines.concat([ "", "## Columns not imported", "" ], listed(columns_not_imported, none: "none"))
        lines.concat([ "", "## Size rules: failed: #{rules_failure}" ]) if rules_failure
        rules.sort.each do |size, diffs|
          lines.concat([ "", "## #{size}", "", "The file's values → the new size rules.", "" ], listed(diffs, none: "No difference."))
        end
        "#{lines.join("\n")}\n"
      end

      private

      def listed(items, none:) = items && (items.empty? ? [ none ] : items.map { "- #{it}" })
    end

    # The file's tables and the models their rows are read into.
    TABLES = { "themes" => "Design::Theme", "paper_sizes" => "Design::PaperSize", "document_designs" => "Design::DocumentDesign",
               "paragraph_styles" => "Design::ParagraphStyle", "heading_elements" => "Design::HeadingElement",
               "table_styles" => "Design::TableStyle" }.freeze

    def initialize(path, theme:)
      @path = path.to_s
      @theme = theme
    end

    def import!
      raise BookDesignFile::Error, "#{@theme.name} (#{@theme.locale}) is published; a published design never changes" if @theme.published?

      open_file do
        before = current_values
        Design::Theme.transaction do
          reset_children(@theme)
          @theme.update!(**theme_row, **CLEAN, source_file: File.basename(@path), imported_at: Time.current, check_result: nil, checked_at: nil)
          write_rows(@theme, size_row(SIZE))
          Design::ThemeStyleSeeder.call(@theme)
          Design::ParagraphStyleNormalizer.compact!(@theme)
        end
        @theme.reload
        design = BookDesignFile::DesignWriter.new(@theme).design
        replaced = diff(before, design_values(design, SIZE), doc_types: design.doc_types.keys) if before
        Design::ThemeDbExportService.new(@theme).export!
        report = Report.new(replaced: replaced, columns_not_imported: columns_not_imported)
        begin
          report.with(rules: rules_report(design))
        rescue StandardError => e
          report.with(rules_failure: e.message)
        end
      end
    end

    # The file's theme row: {"name", "locale"}.
    def file_theme = open_file { rows("SELECT name, locale FROM themes LIMIT 1").first.slice("name", "locale") }

    # Why the file is not this theme's, or nil: another locale, or (unless force) another name
    # (parameterized; NFC where a name has no ASCII to parameterize).
    def mismatch(force: false)
      file = file_theme
      return "#{@path} is #{file["locale"]}; #{@theme.name} is #{@theme.locale}" if file["locale"] != @theme.locale
      return if force || name_key(file["name"]) == name_key(@theme.name)

      "#{@path} is #{file["name"].inspect}, not #{@theme.name.inspect} (FORCE=1 imports it anyway)"
    end

    # The file's values at `size`, resolved: its rows for that size written into a scratch theme
    # (rolled back) and read as design.yml.
    def file_values(size)
      open_file do
        values = nil
        Design::Theme.transaction(requires_new: true) do
          scratch = Design::Theme.create!(name: "curated #{SecureRandom.hex(4)}", locale: @theme.locale, **theme_row.symbolize_keys, **CLEAN)
          reset_children(scratch)
          write_rows(scratch, size_row(size))
          Design::ThemeStyleSeeder.call(scratch)
          values = design_values(BookDesignFile::DesignWriter.new(scratch.reload).design, size)
          raise ActiveRecord::Rollback
        end
        values
      end
    end

    # A design resolved at `size`, flat: "page.margins.top", "theme.base_body_font",
    # "<doc type>.styles.<name>.<field>", "<doc type>.layout.<column>" → value.
    def design_values(design, size)
      resolved = BD::Resolver.new(design, size: size).call
      out = {}
      resolved.page.each { |key, value| value.is_a?(Hash) ? value.each { out["page.#{key}.#{_1}"] = _2 } : out["page.#{key}"] = value }
      resolved.theme.each { out["theme.#{_1}"] = _2 }
      resolved.doc_types.each do |type|
        resolved.styles(type).each { |name, fields| fields.each { out["#{type}.styles.#{name}.#{_1}"] = _2 } }
        resolved.layout(type).each { out["#{type}.layout.#{_1}"] = _2 }
      end
      out.compact
    end

    private

    # A converted design: rules, no size overrides (the ones kept were keyed to the rows replaced).
    CLEAN = { kind: "rules", size_overrides: {} }.freeze

    def name_key(name)
      name = name.to_s.unicode_normalize(:nfc)
      name.parameterize.presence || name
    end

    def open_file
      return yield if @db

      Dir.mktmpdir("curated") do |dir|
        copy = File.join(dir, File.basename(@path))
        FileUtils.cp(@path, copy)
        Design::HeadingStyleSeparation.call_db(copy)
        @db = SQLite3::Database.new(copy, results_as_hash: true)
        yield
      ensure
        @db&.close
        @db = nil
      end
    end

    def rows(sql, *binds) = @db.execute(sql, binds)

    # A NULL in the file keeps the theme's value (its description; a default table style, which a
    # file from before the column lacks).
    def theme_row = rows("SELECT * FROM themes LIMIT 1").first.slice(*THEME_FIELDS & Design::Theme.column_names).compact

    def size_row(key)
      rows("SELECT * FROM paper_sizes ORDER BY id").find { BD::HouseRules.size_key(it["width_mm"], it["height_mm"]) == key } or
        raise BookDesignFile::Error, "#{@path}: no #{key} size"
    end

    # The theme's 152x225 design resolved, or nil: it has none, or its rows are invalid.
    def current_values
      ps = @theme.paper_sizes.detect { BD::HouseRules.size_key(it.width_mm, it.height_mm) == SIZE } or return
      design_values(BookDesignFile::DesignWriter.new(@theme, paper_size: ps).design, SIZE)
    rescue BD::DesignFile::Invalid, BookDesignFile::DesignWriter::NoPaperSize
      nil
    end

    # "table.column" for each column of the file's tables that is neither a model column nor SKIP.
    def columns_not_imported
      TABLES.flat_map do |table, model|
        names = model.constantize.column_names
        rows("PRAGMA table_info(#{table})").map { it["name"] }.reject { names.include?(it) || SKIP.include?(it) }.map { "#{table}.#{it}" }
      end
    end

    def reset_children(theme)
      theme.paper_sizes.destroy_all
      theme.base_paragraph_styles.destroy_all
      theme.table_styles.destroy_all
    end

    # As Loader applies a package's rows: each design's generated styles are replaced by the file's.
    def write_rows(theme, size)
      rows("SELECT * FROM paragraph_styles WHERE styleable_type = 'Theme' ORDER BY id").each do
        theme.base_paragraph_styles.create!(style(it))
      end
      ps = theme.paper_sizes.create!(columns(Design::PaperSize, size))
      rows("SELECT * FROM document_designs WHERE paper_size_id = ? ORDER BY id", size["id"]).each { write_design(ps, it) }
      ps.document_designs.where(body_line_count: ps.body_line_count).update_all(body_line_count: nil)
      rows("SELECT * FROM table_styles ORDER BY id").each { theme.table_styles.create!(columns(Design::TableStyle, it)) }
    end

    def write_design(ps, row)
      design = ps.document_designs.create!(columns(Design::DocumentDesign, row))
      styles = rows("SELECT * FROM paragraph_styles WHERE styleable_type = 'DocumentDesign' AND styleable_id = ? ORDER BY id", row["id"])
      design.paragraph_styles.where.not(name: styles.map { it["name"] }).delete_all
      rows("SELECT * FROM heading_elements WHERE document_design_id = ? ORDER BY position", row["id"]).each do
        design.heading_elements.create!(columns(Design::HeadingElement, it))
      end
      styles.each { design.upsert_paragraph_style!(it["name"], style(it).symbolize_keys) }
    end

    def style(row)
      columns(Design::ParagraphStyle, row).tap { it["dropcap"] = JSON.parse(it["dropcap"]) if it["dropcap"].is_a?(String) }
    end

    def columns(model, row) = row.slice(*model.column_names).except(*SKIP)

    def rules_report(design)
      sizes = rows("SELECT * FROM paper_sizes ORDER BY id").map { BD::HouseRules.size_key(it["width_mm"], it["height_mm"]) } - [ SIZE ]
      sizes.to_h { [ it, diff(file_values(it), design_values(design, it), doc_types: design.doc_types.keys) ] }
    end

    # "key: before → after" for each value that differs. A change most doc types share (a theme
    # style they inherit) is listed once, as "every doc type[ but x, y].<rest>", not 22 times;
    # the doc types that differ keep their own lines.
    def diff(before, after, doc_types: [])
      changes = (before.keys | after.keys).sort.filter_map do |key|
        a, b = before[key], after[key]
        [ key, "#{show(a, b)} → #{show(b, a)}" ] unless same?(a, b)
      end
      shared = changes.filter_map { |key, change| (type, rest = key.split(".", 2)) && doc_types.include?(type) && [ type, rest, change ] }
                      .group_by { |_type, rest, change| [ rest, change ] }
                      .select { |_, hits| hits.size > 1 && hits.size * 2 > doc_types.size }
                      .transform_values { |hits| hits.map(&:first) }
      changes.filter_map do |key, change|
        type, rest = key.split(".", 2)
        hits = shared[[ rest, change ]] if doc_types.include?(type)
        next "#{key}: #{change}" unless hits
        next unless type == hits.first

        but = doc_types - hits
        "every doc type#{" but #{but.join(', ')}" if but.any?}.#{rest}: #{change}"
      end
    end

    def same?(a, b) = a.is_a?(Numeric) && b.is_a?(Numeric) ? (a.to_f - b.to_f).abs < 0.001 : a == b

    # Two decimals, or three where the other number rounds to the same two (not "18 → 18").
    def show(value, other = nil)
      return "—" if value.nil?
      return value.to_s unless value.is_a?(Numeric)

      places = other.is_a?(Numeric) && number(value, 2) == number(other, 2) ? 3 : 2
      number(value, places)
    end

    def number(value, places) = value.to_f.round(places).to_s.sub(/\.0\z/, "")
  end
end
