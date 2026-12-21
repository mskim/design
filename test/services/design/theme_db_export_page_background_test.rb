require "test_helper"
require "sqlite3"

# Images B: how a page type's full-page background picture shows reaches the .db (bookcheego's), the
# defaults where unset; the .db holds no pictures. A host without the columns still exports (NULLs).
class Design::ThemeDbExportPageBackgroundTest < ActiveSupport::TestCase
  COLUMNS = %w[page_bg_pages page_bg_fit page_bg_opacity].freeze

  setup do
    @theme = Design::Theme.create!(name: "PB #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter", page_bg_pages: "every", page_bg_fit: "fit", page_bg_opacity: 35)
    @ps.document_designs.create!(doc_type: "title_page")
  end

  test "export writes the three columns; a row left alone has the defaults" do
    path = Design::ThemeDbExportService.new(@theme).export!
    db = SQLite3::Database.new(path)
    db.results_as_hash = true
    rows = db.execute("SELECT doc_type, #{COLUMNS.join(', ')} FROM document_designs").to_h { [ it["doc_type"], it.values_at(*COLUMNS) ] }
    assert_equal({ "chapter" => [ "every", "fit", 35 ], "title_page" => [ "opening", "fill", 100 ] }, rows)
  ensure
    db&.close
    File.delete(path) if path && File.exist?(path)
  end

  test "a record loaded without the columns exports NULLs" do
    partial = Design::DocumentDesign.select(Design::DocumentDesign.column_names - COLUMNS).find(@chapter.id)
    values = Design::ThemeDbExportService.new(@theme).send(:document_design_values, partial)

    assert_equal 57, values.size
    assert_equal [ nil, nil, nil ], values[-5, 3] # the three; then created_at, updated_at
  end
end
