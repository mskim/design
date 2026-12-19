require "sqlite3"
require "designcraft_rb"

module Design
  # Spec 2026-12-19 §8 "Conversion": one of book_write's curated theme files (themes/<name>.db,
  # ThemeDbExportService's format) read into a theme in place. The theme keeps its id and name;
  # its rows become the file's 152x225 rows (D12: the other sizes' values came from the old size
  # rules and are dropped; a doc type's body_line_count equal to the page's goes too). As
  # book_write renders the file, its heading styles are separated first
  # (HeadingStyleSeparation.call_db, on a copy). The import then ends as every import does:
  # default styles seeded, doc-type rows compacted, the theme's .db exported.
  #
  #   report = Design::CuratedThemeImport.new("themes/classic-ko.db", theme: Design::Theme.find(7)).import!
  #   report.replaced   # the resolved values at 152x225 that differ from the rows replaced
  #   report.rules      # { size => the file's values that the new size rules change }
  class CuratedThemeImport
    SIZE = "152x225"
    SKIP = %w[id theme_id paper_size_id document_design_id styleable_type styleable_id created_at updated_at].freeze
    THEME_FIELDS = %w[base_body_font base_body_font_size base_heading_font description].freeze
    BD = DesignCraftRb::BookDesign

    Report = Data.define(:replaced, :rules) do
      def to_markdown(title)
        lines = [ "# #{title}: conversion report", "", "## Against the rows replaced (#{SIZE}, resolved)", "" ]
        lines.concat(replaced.empty? ? [ "No difference." ] : replaced.map { "- #{it}" })
        rules.sort.each do |size, diffs|
          lines.concat([ "", "## #{size}", "", "The file's values → the new size rules.", "" ])
          lines.concat(diffs.empty? ? [ "No difference." ] : diffs.map { "- #{it}" })
        end
        "#{lines.join("\n")}\n"
      end
    end

    def initialize(path, theme:)
      @path = path.to_s
      @theme = theme
    end

    def import!
      open_file do
        before = current_values
        Design::Theme.transaction do
          reset_children(@theme)
          @theme.update!(theme_row)
          write_rows(@theme, size_row(SIZE))
          Design::ThemeStyleSeeder.call(@theme)
          Design::ParagraphStyleNormalizer.compact!(@theme)
        end
        @theme.reload
        Design::ThemeDbExportService.new(@theme).export!
        design = BookDesignFile::DesignWriter.new(@theme).design
        Report.new(replaced: diff(before, design_values(design, SIZE), doc_types: design.doc_types.keys), rules: rules_report(design))
      end
    end

    # The file's values at `size`, resolved: its rows for that size written into a scratch theme
    # (rolled back) and read as design.yml.
    def file_values(size)
      open_file do
        values = nil
        Design::Theme.transaction(requires_new: true) do
          scratch = Design::Theme.create!(name: "curated #{SecureRandom.hex(4)}", locale: @theme.locale, **theme_row.symbolize_keys)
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

    def theme_row = rows("SELECT * FROM themes LIMIT 1").first.slice(*THEME_FIELDS)

    def size_row(key)
      rows("SELECT * FROM paper_sizes ORDER BY id").find { BD::HouseRules.size_key(it["width_mm"], it["height_mm"]) == key } or
        raise ArgumentError, "#{@path}: no #{key} size"
    end

    def current_values
      ps = @theme.paper_sizes.detect { BD::HouseRules.size_key(it.width_mm, it.height_mm) == SIZE } or return {}
      design_values(BookDesignFile::DesignWriter.new(@theme, paper_size: ps).design, SIZE)
    rescue BD::DesignFile::Invalid, BookDesignFile::DesignWriter::NoPaperSize
      {}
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
        [ key, "#{show(a)} → #{show(b)}" ] unless same?(a, b)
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

    def show(value)
      return "—" if value.nil?
      return value.to_f.round(2).to_s.sub(/\.0\z/, "") if value.is_a?(Numeric)

      value.to_s
    end
  end
end
