require "test_helper"
require "designcraft_rb"

# design.yml read back as the rows Loader applies (Exporter#theme_attributes' shape): full rows,
# a style field the file leaves out nil, a layout column the file leaves out its default.
class Design::DesignReaderTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign

  def design(changes = {})
    BD::DesignFile.new({
      "kind" => "rules", "book_types" => [ "novel" ], "default_size" => "152x225",
      "theme" => { "base_body_font" => "NotoSerifKR-Regular", "base_body_font_size" => 10.0, "base_heading_font" => "NotoSansKR-Bold" },
      "page" => { "margins" => { "top" => 18.0, "bottom" => 28.0, "left" => 22.0, "right" => 22.0, "binding" => 3.0 }, "body_line_count" => 23 },
      "styles" => { "body" => { "font_size" => 10.0 } },
      "table_styles" => { "grid" => { "border_width" => 0.5 } },
      "doc_types" => { "chapter" => { "layout" => { "heading_height_in_lines" => 8 },
                                      "heading_elements" => [ { "element_type" => "title", "style_name" => "title" } ],
                                      "styles" => { "title" => { "font_size" => 24.0 } } } }
    }.merge(changes))
  end

  test "rows for every part, at the default size" do
    rows = Design::BookDesignFile::DesignReader.new(design).theme_attributes
    assert_equal "NotoSerifKR-Regular", rows.dig("theme", "base_body_font")
    body = rows["paragraph_styles"].find { it["name"] == "body" }
    assert_equal 10.0, body["font_size"]
    assert body.key?("font") && body["font"].nil?

    ps = rows["paper_size"]
    assert_equal [ "152mmx225mm", "신국판", 152, 225, 23, 18.0, 3.0 ],
                 ps.values_at("size_name", "local_name", "width_mm", "height_mm", "body_line_count", "top_margin_mm", "binding_margin_mm")

    chapter = rows["document_designs"].find { it["doc_type"] == "chapter" }
    assert_equal 8, chapter["heading_height_in_lines"]
    assert_equal Design::DocumentDesign.column_defaults["column_count"], chapter["column_count"]
    assert_equal [ [ "title", "title", 1 ] ], chapter["heading_elements"].map { it.values_at("element_type", "style_name", "position") }
    assert_equal 24.0, chapter["paragraph_styles"].find { it["name"] == "title" }["font_size"]
    assert_equal [ [ "grid", 0.5 ] ], rows["table_styles"].map { it.values_at("name", "border_width") }
  end

  test "the theme's own columns come from the file" do
    reader = Design::BookDesignFile::DesignReader.new(design("size_overrides" => { "210x297" => { "page" => { "body_line_count" => 38 } } }))
    assert_equal({ "kind" => "rules", "book_types" => [ "novel" ], "size_overrides" => { "210x297" => { "page" => { "body_line_count" => 38 } } } },
                 reader.theme_columns)
    assert_equal [ 152, 225 ], reader.page_size_mm
  end

  test "a doc type's table styles come back as rows of that doc type" do
    reader = Design::BookDesignFile::DesignReader.new(design("doc_types" => { "chapter" => { "table_styles" => { "grid" => { "border_width" => 1.0 } } } }))
    rows = reader.theme_attributes["table_styles"]
    assert_includes rows, { "border_width" => 1.0, "name" => "grid", "doc_type" => "chapter" }
    assert_includes rows, { "border_width" => 0.5, "name" => "grid" }
  end

  test "parts set to null read as empty" do
    reader = Design::BookDesignFile::DesignReader.new(design("theme" => nil, "page" => nil, "styles" => nil, "table_styles" => nil,
                                                              "doc_types" => { "chapter" => nil }))
    rows = reader.theme_attributes
    assert_equal [ {}, [], [] ], rows.values_at("theme", "paragraph_styles", "table_styles")
    assert_equal [ 152, 225 ], rows["paper_size"].values_at("width_mm", "height_mm")
    chapter = rows["document_designs"].find { it["doc_type"] == "chapter" }
    assert_equal [ [], [] ], chapter.values_at("heading_elements", "paragraph_styles")
    assert_equal Design::DocumentDesign.column_defaults["column_count"], chapter["column_count"]
  end

  test "a doc type's null parts and null page margins read as empty" do
    entry = { "layout" => nil, "heading_elements" => nil, "styles" => nil, "table_styles" => nil }
    reader = Design::BookDesignFile::DesignReader.new(design("page" => { "margins" => nil }, "doc_types" => { "chapter" => entry }))
    rows = reader.theme_attributes
    chapter = rows["document_designs"].find { it["doc_type"] == "chapter" }
    assert_equal [ [], [] ], chapter.values_at("heading_elements", "paragraph_styles")
    assert_equal [ [ "grid", nil ] ], rows["table_styles"].map { it.values_at("name", "doc_type") }
  end

  test "a size that is no standard one is named by its mm, as the Loader names it" do
    ps = Design::BookDesignFile::DesignReader.new(design("default_size" => "200x200")).theme_attributes["paper_size"]
    assert_equal [ "200mmx200mm", "200x200", 200, 200 ], ps.values_at("size_name", "local_name", "width_mm", "height_mm")
  end
end
