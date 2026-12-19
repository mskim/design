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
end
