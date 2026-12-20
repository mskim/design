require "test_helper"
require "designcraft_rb"

class Design::MaterializerTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign

  DESIGN = {
    "kind" => "rules", "default_size" => "152x225",
    "theme" => { "base_body_font" => "Serif", "base_body_font_size" => 9.5, "base_heading_font" => "SerifBold" },
    "page" => { "margins" => { "top" => 18.0, "bottom" => 28.0, "left" => 22.0, "right" => 22.0, "binding" => 3.0 }, "body_line_count" => 23 },
    "styles" => { "body" => { "font" => "Serif", "font_size" => 9.5 }, "title" => { "font" => "SerifBold", "font_size" => 24.0 } },
    "table_styles" => { "grid" => { "border_width" => 0.5 } },
    "doc_types" => {
      "chapter" => { "layout" => { "column_count" => 2 }, "styles" => { "body" => { "first_line_indent" => 9.5 } },
                     "heading_elements" => [ { "element_type" => "title", "style_name" => "title" } ] },
      "foreword" => {}
    }
  }.freeze

  def materialize(size = "152x225")
    resolved = BD::Resolver.new(BD::DesignFile.new(DESIGN), size: size).call
    Design::BookDesignFile::Materializer.new(resolved, name: "M", locale: "ko")
  end

  PAGE_REF = "images/#{'a' * 64}.png".freeze
  HEADING_REF = "images/#{'b' * 64}.svg".freeze
  FILES = { PAGE_REF => "/pictures/page.png", HEADING_REF => "/pictures/heading.svg" }.freeze

  # DESIGN with its chapter naming both pictures, fitted.
  def with_pictures(size: "152x225", images: nil)
    data = DESIGN.deep_dup
    data["doc_types"]["chapter"]["layout"] = data["doc_types"]["chapter"]["layout"].merge(
      "heading_bg_image" => HEADING_REF, "page_bg_image" => PAGE_REF, "page_bg_fit" => "fit")
    resolved = BD::Resolver.new(BD::DesignFile.new(data), size: size).call
    Design::BookDesignFile::Materializer.new(resolved, name: "M", locale: "ko", images: images)
  end

  test "builds the theme, its one paper size and every doc type, saving nothing" do
    m = materialize
    assert_no_difference -> { Design::Theme.count + Design::PaperSize.count + Design::DocumentDesign.count + Design::ParagraphStyle.count } do
      m.document_design("chapter")
    end
    assert m.theme.new_record?
    assert_equal "Serif", m.theme.base_body_font
    assert_equal [ 152, 225 ], [ m.paper_size.width_mm.to_i, m.paper_size.height_mm.to_i ]
    assert_equal 23, m.paper_size.body_line_count
    assert_equal 18.0, m.paper_size.top_margin_mm.to_f
    assert_equal %w[chapter foreword], m.document_designs.map(&:doc_type)
  end

  test "a doc type's own rows are its resolved styles, and merged_paragraph_styles is them" do
    foreword = materialize.document_design("foreword")
    body = foreword.merged_paragraph_styles.find { it.name == "body" }
    assert_equal 9.5, body.font_size.to_f
    assert_equal 9.5, body.first_line_indent.to_f
    assert_equal "Serif", body.font
    assert_equal foreword.paper_size.theme, foreword.theme
  end

  test "layout, heading elements and table styles come through" do
    chapter = materialize.document_design("chapter")
    assert_equal 2, chapter.column_count
    assert_equal 10, chapter.gutter.to_i, "a column the design doesn't set keeps its default"
    assert_equal [ "title" ], chapter.heading_elements.map(&:element_type)
    assert_equal [ "grid" ], materialize.theme.table_styles.map(&:name)
  end

  test "a derived size materializes at that size" do
    a4 = materialize("210x297")
    assert_equal [ 210, 297 ], [ a4.paper_size.width_mm.to_i, a4.paper_size.height_mm.to_i ]
    assert_equal 40, a4.paper_size.body_line_count
    assert_equal 31.5, a4.document_design("chapter").merged_paragraph_styles.find { it.name == "title" }.font_size.to_f
    assert_equal "A4", a4.paper_size.local_name
  end

  test "a file's linkage and identity keys are ignored" do
    data = Marshal.load(Marshal.dump(DESIGN))
    data["styles"]["body"].merge!("styleable_type" => "X", "id" => 99, "styleable_id" => 99)
    data["doc_types"]["chapter"]["layout"].merge!("paper_size_id" => 99, "doc_type" => "poem", "id" => 99)
    data["table_styles"]["grid"].merge!("theme_id" => 99, "id" => 99)
    resolved = BD::Resolver.new(BD::DesignFile.new(data), size: "152x225").call
    m = Design::BookDesignFile::Materializer.new(resolved, name: "M", locale: "ko")
    chapter = m.document_design("chapter")
    assert_equal "chapter", chapter.doc_type
    assert_same m.paper_size, chapter.paper_size
    assert_nil chapter.id
    body = chapter.paragraph_styles.find { it.name == "body" }
    assert_same chapter, body.styleable
    assert_nil body.id
    assert_nil m.theme.table_styles.first.id
    assert_same m.theme, m.theme.table_styles.first.theme
  end

  test "a build that fails fails again, never half built" do
    m = materialize
    calls = 0
    m.define_singleton_method(:build_design) { |*| (calls += 1) && raise("boom") }
    2.times { assert_raises(RuntimeError) { m.paper_size } }
    assert_equal 2, calls
  end

  test "fields the records have no column for are reported as warnings, and the design still materializes" do
    design = Marshal.load(Marshal.dump(DESIGN))
    design["styles"]["body"]["font_sise"] = 10
    design["table_styles"]["grid"]["bar"] = 1
    design["doc_types"]["chapter"]["layout"]["foo"] = 1
    resolved = BD::Resolver.new(BD::DesignFile.new(design), size: "152x225").call
    m = Design::BookDesignFile::Materializer.new(resolved, name: "M", locale: "ko")

    assert_equal "chapter", m.document_design("chapter").doc_type
    assert_includes m.warnings, "chapter layout: unknown field foo"
    assert_includes m.warnings, "chapter styles.body: unknown field font_sise"
    assert_includes m.warnings, "table_styles.grid: unknown field bar"
    assert_empty materialize.warnings
  end

  test "a picture the layout names is the image source's file: not a column, not a warning" do
    m = with_pictures(images: FILES.method(:fetch))
    chapter = m.document_design("chapter")
    assert_equal "/pictures/page.png", chapter.picture_path("page_bg_image")
    assert_equal "/pictures/heading.svg", chapter.picture_path(:heading_bg_image)
    assert_equal "fit", chapter.page_bg_fit
    refute chapter.page_bg_image.attached?
    assert_empty m.warnings.grep(/bg_image/)
  end

  test "at another size the pictures are the same files" do
    assert_equal "/pictures/page.png", with_pictures(size: "210x297", images: FILES.method(:fetch)).document_design("chapter").picture_path("page_bg_image")
  end

  test "a design naming a picture with no image source raises when built" do
    error = assert_raises(Design::BookDesignFile::Error) { with_pictures.document_design("chapter") }
    assert_match "no image source", error.message
  end
end
