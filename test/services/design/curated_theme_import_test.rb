require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §8 "Conversion" and §10 "Conversion": a curated file imported in place keeps
# only its 신국판 size, resolves there to the file's own values exactly, and reports what the
# new size rules change at its other sizes.
class Design::CuratedThemeImportTest < ActiveSupport::TestCase
  FILE = Rails.root.join("test/fixtures/files/curated-classic-ko.db").to_s

  setup do
    @theme = Design::Theme.create!(name: "Classic", locale: "ko")
    @theme.paper_sizes.create!(size_name: "152mmx225mm", local_name: "신국판", width_mm: 152, height_mm: 225)
  end

  def import = Design::CuratedThemeImport.new(FILE, theme: @theme)

  test "the theme keeps its id and gets the file's 152x225 size only" do
    id = @theme.id
    import.import!
    @theme.reload
    assert_equal id, @theme.id
    assert_equal [ [ 152, 225, 23 ] ], @theme.paper_sizes.map { [ it.width_mm.to_i, it.height_mm.to_i, it.body_line_count ] }
    ps = @theme.default_paper_size
    assert_equal [ 22.0, 18.0, 22.0, 28.0, 3.0 ], %i[left_margin_mm top_margin_mm right_margin_mm bottom_margin_mm binding_margin_mm].map { ps[it].to_f }
    assert_equal 22, ps.document_designs.count
    assert_equal 0, ps.document_designs.where(body_line_count: 23).count
    assert_equal 2, ps.document_designs.find_by(doc_type: "chapter").paragraph_styles.find_by(name: "body").dropcap["lines"]
  end

  test "at 152x225 the converted design resolves to the file's own values" do
    importer = import
    importer.import!
    design = Design::BookDesignFile::DesignWriter.new(@theme.reload).design
    assert_equal importer.file_values("152x225"), importer.design_values(design, "152x225")
  end

  test "the rules report lists what the new size rules change at the other sizes" do
    report = import.import!
    assert_equal %w[128x188 148x210 176x248 188x257 210x297], report.rules.keys.sort
    assert_includes report.rules["176x248"], "page.body_line_count: 25 → 28"
    assert_includes report.to_markdown("Classic"), "## 176x248"
  end

  test "importing the same file again changes nothing" do
    import.import!
    assert_equal [], import.import!.replaced
  end

  # --- final-review fixes ----------------------------------------------------------------------

  test "a published theme is refused first thing: its rows and updated_at unchanged" do
    @theme.update_columns(state: "published", updated_at: 2.days.ago)
    before = [ @theme.reload.updated_at, @theme.paper_sizes.pluck(:id) ]
    error = assert_raises(Design::BookDesignFile::Error) { import.import! }
    assert_equal "Classic (ko) is published; a published design never changes", error.message
    assert_equal before, [ @theme.reload.updated_at, @theme.paper_sizes.pluck(:id) ]
  end

  test "a conversion starts clean: rules, no size overrides, no check, the file as its source" do
    @theme.update_columns(kind: "template", size_overrides: { "210x297" => { "page" => { "body_line_count" => 38 } } },
                          check_result: { "status" => "passed" }, checked_at: 1.day.ago, source_file: "old.db")
    import.import!
    @theme.reload
    assert_equal [ "rules", {}, nil, nil, "curated-classic-ko.db" ],
                 [ @theme.kind, @theme.size_overrides, @theme.check_result, @theme.checked_at, @theme.source_file ]
    assert_in_delta Time.current, @theme.imported_at, 1.minute
  end

  test "a NULL description in the file keeps the theme's" do
    @theme.update!(description: "The house serif")
    import.import!
    assert_equal "The house serif", @theme.reload.description
  end

  test "the new size's override marks are the ones the Loader gives the same row" do
    import.import!
    row = SQLite3::Database.new(FILE, results_as_hash: true).then { |db| db.execute("SELECT * FROM paper_sizes").find { it["width_mm"].to_i == 152 }.tap { db.close } }
    loader = Design::BookDesignFile::Loader.allocate
    loader.instance_variable_set(:@page_size_mm, [ 152, 225 ])
    other = Design::Theme.create!(name: "Other", locale: "ko")
    expected = loader.send(:create_paper_size, other, row).reload.overridden_fields
    assert_equal expected.sort, @theme.reload.default_paper_size.overridden_fields.sort
  end

  test "the report lists the file's columns the models lack" do
    report = import.import!
    assert_equal [], report.columns_not_imported
    assert_includes report.to_markdown("Classic"), "## Columns not imported\n\nnone"

    copy = File.join(Dir.mktmpdir, "curated-classic-ko.db")
    FileUtils.cp(FILE, copy)
    SQLite3::Database.new(copy).then { it.execute("ALTER TABLE paper_sizes ADD COLUMN bleed_mm REAL"); it.close }
    report = Design::CuratedThemeImport.new(copy, theme: @theme).import!
    assert_equal [ "paper_sizes.bleed_mm" ], report.columns_not_imported
    assert_includes report.to_markdown("Classic"), "- paper_sizes.bleed_mm"
  end

  test "a theme with no 152x225 design says so instead of listing every value as new" do
    @theme.paper_sizes.destroy_all
    report = import.import!
    assert_nil report.replaced
    markdown = report.to_markdown("Classic")
    section = markdown[/## Against the rows replaced.*?(?=\n## )/m]
    assert_equal "## Against the rows replaced (152x225, resolved)\n\nThe theme had no 152x225 design to compare (or its rows were invalid).\n", section
  end

  test "a size-rules failure still leaves the report on the rows replaced" do
    importer = import
    importer.define_singleton_method(:file_values) { |*| raise BD_ERROR, "boom" }
    report = importer.import!
    assert_equal [], import.import!.replaced
    assert_kind_of Array, report.replaced
    assert_includes report.to_markdown("Classic"), "## Size rules: failed: boom"
  end
  BD_ERROR = Class.new(StandardError)

  test "the file's theme and a mismatch with the theme imported over" do
    assert_equal({ "name" => "classic", "locale" => "ko" }, import.file_theme)
    assert_nil import.mismatch

    @theme.update_columns(name: "Modern")
    assert_match(/classic.*Modern/, import.mismatch)
    assert_nil import.mismatch(force: true)

    @theme.update_columns(name: "Classic", locale: "en")
    assert_match(/ko.*en/, import.mismatch(force: true))
  end

  test "a file without 152x225 is a BookDesignFile::Error" do
    copy = File.join(Dir.mktmpdir, "curated-classic-ko.db")
    FileUtils.cp(FILE, copy)
    SQLite3::Database.new(copy).then { it.execute("DELETE FROM paper_sizes WHERE width_mm = 152"); it.close }
    error = assert_raises(Design::BookDesignFile::Error) { Design::CuratedThemeImport.new(copy, theme: @theme).import! }
    assert_match(/no 152x225 size/, error.message)
  end

  test "a value that rounds to the same two decimals shows three" do
    importer = import
    assert_equal [ "x: 18 → 18.004" ], importer.send(:diff, { "x" => 18.0 }, { "x" => 18.004 })
    assert_equal [ "x: 18.12 → 18.5" ], importer.send(:diff, { "x" => 18.123 }, { "x" => 18.5 })
    assert_equal [], importer.send(:diff, { "x" => 18.0 }, { "x" => 18.0004 })
  end

  test "a change most doc types share is listed once, as every doc type but the rest" do
    types = %w[chapter poem toc foreword]
    before = types.to_h { [ "#{it}.styles.body.font_size", 10 ] }.merge("foreword.styles.body.font_size" => 11)
    after = types.to_h { [ "#{it}.styles.body.font_size", 9.5 ] }
    assert_equal [ "every doc type but foreword.styles.body.font_size: 10 → 9.5", "foreword.styles.body.font_size: 11 → 9.5" ],
                 import.send(:diff, before, after, doc_types: types)

    all = types.to_h { [ "#{it}.layout.column_count", 1 ] }
    assert_equal [ "every doc type.layout.column_count: 1 → 2" ],
                 import.send(:diff, all, all.transform_values { 2 }, doc_types: types)

    # Half or fewer: each keeps its own line.
    two = { "chapter.layout.gutter" => 4, "poem.layout.gutter" => 4 }
    assert_equal [ "chapter.layout.gutter: 4 → 5", "poem.layout.gutter: 4 → 5" ],
                 import.send(:diff, two, two.transform_values { 5 }, doc_types: types)
  end
end
