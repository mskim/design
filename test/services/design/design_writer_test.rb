require "test_helper"
require "designcraft_rb"

class Design::DesignWriterTest < ActiveSupport::TestCase
  setup do
    @theme = Design::Theme.create!(name: "W #{SecureRandom.hex(3)}", locale: "ko", base_body_font: "Serif",
                                   base_body_font_size: 9.5, base_heading_font: "SerifBold")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.find_or_create_by!(doc_type: "chapter")
    @foreword = @ps.document_designs.find_or_create_by!(doc_type: "foreword")
    @theme.base_paragraph_styles.find_or_create_by!(name: "zz_body").update!(font: "Serif", font_size: 9.5)
    @chapter.paragraph_styles.find_or_create_by!(name: "zz_body").update!(first_line_indent: 9.5)
    @foreword.paragraph_styles.find_or_create_by!(name: "zz_empty")
  end

  def writer(**options) = Design::BookDesignFile::DesignWriter.new(@theme, **options)

  test "the theme's size is the default size, its margins and line count the page" do
    data = writer.to_h
    assert_equal "rules", data["kind"]
    assert_equal "152x225", data["default_size"]
    assert_equal @ps.reload.body_line_count, data.dig("page", "body_line_count")
    assert_equal @ps.top_margin_mm.to_f, data.dig("page", "margins", "top")
    assert_equal({ "base_body_font" => "Serif", "base_body_font_size" => 9.5, "base_heading_font" => "SerifBold",
                   "default_table_style" => "zebra" }, data["theme"])
  end

  test "theme rows go to styles, doc-type rows to their doc type, sparse, empty rows kept" do
    data = writer.to_h
    assert_equal "Serif", data.dig("styles", "zz_body", "font")
    assert_equal 9.5, data.dig("styles", "zz_body", "font_size")
    assert_equal({ "first_line_indent" => 9.5 }, data.dig("doc_types", "chapter", "styles", "zz_body"))
    assert_equal({}, data.dig("doc_types", "foreword", "styles", "zz_empty"))
  end

  test "layout keeps only values that differ from the column default" do
    @chapter.update_columns(column_count: 2, gutter: 10)
    layout = writer.to_h.dig("doc_types", "chapter", "layout")
    assert_equal 2, layout["column_count"]
    refute layout.key?("gutter"), "10 is the default"
    refute layout.key?("doc_type")
    refute layout.key?("paper_size_id")
  end

  test "a stored NULL whose column has a default is written as an explicit nil" do
    @chapter.update_columns(gutter: nil)
    layout = writer.to_h.dig("doc_types", "chapter", "layout")
    assert layout.key?("gutter")
    assert_nil layout["gutter"]
  end

  test "heading elements are written in order" do
    @chapter.heading_elements.destroy_all
    @chapter.heading_elements.create!(element_type: "subtitle", style_name: "subtitle", position: 2)
    @chapter.heading_elements.create!(element_type: "title", style_name: "title", position: 1)
    assert_equal [ { "element_type" => "title", "style_name" => "title" }, { "element_type" => "subtitle", "style_name" => "subtitle" } ],
                 writer.to_h.dig("doc_types", "chapter", "heading_elements")
  end

  test "fonts lists every face the design names" do
    assert_includes writer.to_h["fonts"], "Serif"
    assert_includes writer.to_h["fonts"], "SerifBold"
  end

  test "the result is a valid design.yml that reads back the same" do
    yaml = writer.to_yaml
    design = DesignCraftRb::BookDesign::DesignFile.parse(yaml)
    assert_equal writer.to_h, design.data
    assert_equal %w[novel essay autobiography], design.book_types
    assert_equal %w[quiz_book_math], writer(book_types: %w[quiz_book_math]).design.book_types
  end

  test "the theme's kind, book types and size overrides are written" do
    theme = Design::ThemeImportService.new(Rails.root.join("test/fixtures/files/sample.book_design")).import!
    overrides = { "210x297" => { "page" => { "body_line_count" => 38 } } }
    theme.update!(book_types: %w[novel essay], size_overrides: overrides)
    out = Design::BookDesignFile::DesignWriter.new(theme).to_h
    assert_equal [ "rules", %w[novel essay], overrides ], out.values_at("kind", "book_types", "size_overrides")

    theme.update!(kind: "template", size_overrides: {})
    out = Design::BookDesignFile::DesignWriter.new(theme).to_h
    assert_equal "template", out["kind"]
    refute out.key?("size_overrides")
  end
end
