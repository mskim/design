require "test_helper"
require "designcraft_rb"

# A book's override filled into rows (designcraft_rb 0.4.1; spec 2026-12-21 2b §6, §8): a null is
# stored as NULL (a column with a default included) and written back as nil, a removed picture is
# not attached, and edits made at one size are filled scaled at another.
class Design::BookDesignFileFillBookOverridesTest < ActiveSupport::TestCase
  include TestPictures

  BD = DesignCraftRb::BookDesign
  REAL = "designs/classic-ko.design.yml" # book_write's published Classic, default size 152x225

  def real_design = BD::DesignFile.parse(file_fixture(REAL).read)

  def blank_theme = Design::Theme.create!(name: "Book #{SecureRandom.hex(3)}", locale: "ko")

  def fill(design, size:, book:, **options)
    Design::BookDesignFile.fill!(blank_theme, BD::Resolver.new(design, size: size, book_overrides: book).call.design, **options)
  end

  def chapter_of(theme) = theme.default_paper_size.document_designs.find_by!(doc_type: "chapter")

  test "a book's nulls are stored as NULL and inherit" do
    book = { "size" => "152x225", "doc_types" => { "chapter" => {
      "layout" => { "heading_bg_color" => nil },
      "styles" => { "title" => { "text_line_spacing" => nil }, "body" => { "dropcap" => nil } } } } }
    chapter = chapter_of(fill(real_design, size: "152x225", book: book))
    assert_nil chapter.heading_bg_color, "NULL, not the column's white"
    assert_nil chapter.paragraph_styles.find_by!(name: "title").text_line_spacing
    assert_nil chapter.paragraph_styles.find_by!(name: "body").dropcap
    assert_equal 0.0, chapter.merged_paragraph_styles.find { it.name == "title" }.text_line_spacing.to_f, "the theme's title"
  end

  test "a NULL over a column default is written back as nil, so a diff sees it" do
    book = { "size" => "152x225", "doc_types" => { "chapter" => { "layout" => { "heading_bg_color" => nil } } } }
    layout = Design::BookDesignFile::DesignWriter.new(fill(real_design, size: "152x225", book: book)).to_h["doc_types"]["chapter"]["layout"]
    assert layout.key?("heading_bg_color")
    assert_nil layout["heading_bg_color"]
  end

  test "a picture the book removed is not attached; the others are" do
    page, heading = png_bytes(8, 6), svg_bytes
    data = real_design.data
    data["doc_types"]["chapter"]["layout"].merge!("heading_bg_image" => BD::Images.ref(heading), "heading_bg_type" => "image",
                                                  "page_bg_image" => BD::Images.ref(page))
    book = { "size" => "152x225", "doc_types" => { "chapter" => { "layout" => { "heading_bg_image" => nil, "heading_bg_type" => "color" } } } }
    images = { BD::Images.ref(page) => page, BD::Images.ref(heading) => heading }
    chapter = chapter_of(fill(BD::DesignFile.new(data), size: "152x225", book: book, images: images))
    assert_not chapter.heading_bg_image.attached?
    assert_equal page, chapter.page_bg_image.download
  end

  test "edits made at 신국판 are filled scaled at A4" do
    book = { "size" => "152x225", "page" => { "margins" => { "top" => 20.0 }, "body_line_count" => 25 },
             "styles" => { "title" => { "font_size" => 26.0 }, "body" => { "font_size" => 10.0 } } }
    theme = fill(real_design, size: "210x297", book: book)
    paper = theme.default_paper_size
    assert_equal [ 210, 297, 26.4, 43 ], [ paper.width_mm.to_i, paper.height_mm.to_i, paper.top_margin_mm.to_f, paper.body_line_count ]
    styles = theme.base_paragraph_styles.index_by(&:name)
    assert_equal 34.0, styles["title"].font_size.to_f # 26 × 31.5/24, the design's own title at A4
    assert_equal 10.0, styles["body"].font_size.to_f  # body text is never scaled
  end

  # A null or a bad value in a hand-edited file is a refusal (Error), not a 500, and leaves the theme as it was.
  [ [ "start_on_right", nil ], [ "page_bg_fit", nil ], [ "page_bg_opacity", nil ] ].each do |field, value|
    test "a book's #{field}: #{value.inspect} raises Error and leaves the theme as it was" do
      book = { "size" => "152x225", "doc_types" => { "chapter" => { "layout" => { field => value } } } }
      resolved = BD::Resolver.new(real_design, size: "152x225", book_overrides: book).call.design
      target = Design::BookDesignFile.fill!(blank_theme, real_design)
      before = Design::BookDesignFile::DesignWriter.new(target.reload).to_yaml
      assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(target, resolved) }
      assert_equal before, Design::BookDesignFile::DesignWriter.new(target.reload).to_yaml
    end
  end
end
