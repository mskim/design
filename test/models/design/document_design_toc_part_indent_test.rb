require "test_helper"

class Design::DocumentDesignTocPartIndentTest < ActiveSupport::TestCase
  setup do
    theme = Design::Theme.create!(name: "TPI #{SecureRandom.hex(3)}", locale: "ko")
    ps = theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @dd = ps.document_designs.find_by(doc_type: "toc") || ps.document_designs.create!(doc_type: "toc")
  end

  test "unset, a chapter under a part is indented 10 pt" do
    assert_nil @dd.toc_part_indent
    assert_in_delta 10.0, @dd.effective_toc_part_indent
  end

  test "a stored indent is used, 0 included" do
    @dd.update!(toc_part_indent: 14.5)
    assert_in_delta 14.5, @dd.effective_toc_part_indent

    @dd.update!(toc_part_indent: 0)
    assert_in_delta 0.0, @dd.effective_toc_part_indent
  end

  test "the indent is 0–60 pt" do
    [ -1, 60.5 ].each do |indent|
      @dd.toc_part_indent = indent
      assert_not @dd.valid?, indent.inspect
      assert @dd.errors[:toc_part_indent].any?, indent.inspect
    end
  end

  test "the theme .db carries it" do
    @dd.update!(toc_part_indent: 12)
    theme = @dd.paper_size.theme
    Design::ThemeDbExportService.new(theme).export!
    db = SQLite3::Database.new(theme.db_path.to_s)
    assert_in_delta 12.0, db.get_first_value("SELECT toc_part_indent FROM document_designs WHERE id = ?", @dd.id)
  ensure
    db&.close
  end
end
