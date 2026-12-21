require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §4.2 (the logo) and §6 "Studio previews draw an empty logo spot as the grey LOGO
# box": the inside cover's unit logo and the cover's logo block, as placeholders, in previews only.
class Design::LogoSpotTest < ActiveSupport::TestCase
  include TestPreviewPdf

  MM = Design::PaperSize::MM2PT
  # LogoPlaceholder::BOX, #d9d9d9, as the engine paints it: K15.
  K15_FILL = /\b0 0 0 0\.149\d* k\b/

  setup do
    @theme = Design::Theme.create!(name: "Logo #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @inside = @ps.document_designs.create!(doc_type: "inside_cover")
  end

  def rows(dd)
    out = DesignCraftRb::UnitRows.new
    Design::PreviewService.new(dd, paper_size: @ps).send(:populate_database, out)
    out.rows
  end

  def sample_rows(dd) = Design::BookDesignFile::Exporter::Sample.new(dd, paper_size: @ps, work_dir: Dir.tmpdir).rows.rows

  test "the logo spot is on the front page, the spine and the inside cover only" do
    assert_equal %w[front_page seneca inside_cover], Design::LogoSpot::DOC_TYPES
    assert Design::LogoSpot.for(@inside)
    assert_nil Design::LogoSpot.for(@chapter)
  end

  test "its box is logo_width × logo_height in points, 20 mm when unset or 0" do
    assert_in_delta 20 * MM, Design::LogoSpot.for(@inside).width, 0.001
    @inside.update!(logo_width: 30, logo_height: 0)
    spot = Design::LogoSpot.for(@inside)
    assert_in_delta 30 * MM, spot.width, 0.001
    assert_in_delta 20 * MM, spot.height, 0.001
  end

  test "aligned by the logo style, else the publisher's; justify is left; space is never negative" do
    spot = Design::LogoSpot.for(@inside)
    assert_equal [ "center", 0.0, 0.0 ], [ spot.align, spot.space_before, spot.space_after ]
    @inside.set_style_fields!("publisher", "text_align" => "right")
    assert_equal "right", Design::LogoSpot.for(@inside.reload).align
    @inside.paragraph_styles.create!(name: "logo", text_align: "justify", space_before: -3, space_after: 4)
    spot = Design::LogoSpot.for(@inside.reload)
    assert_equal [ "left", 0.0, 4.0 ], [ spot.align, spot.space_before, spot.space_after ]
  end

  test "the inside cover's preview passes the empty spot as the unit's logo placeholder" do
    @inside.update!(logo_width: 30, logo_height: 12)
    logo = rows(@inside)["documents"].first["logo"]
    assert_equal({ "placeholder" => true, "align" => "center", "space_before" => 0.0, "space_after" => 0.0 }, logo.except("width", "height"))
    assert_in_delta 30 * MM, logo["width"], 0.001
    assert_in_delta 12 * MM, logo["height"], 0.001
    assert_empty DesignCraftRb::UnitSpec.logo_problems(logo)
  end

  test "the front page and the spine get a placeholder logo block and the logo style" do
    %w[front_page seneca].each do |type|
      found = rows(@ps.document_designs.create!(doc_type: type))
      block = found["paragraphs"].find { it["block_type"] == "logo" }
      assert block, type
      assert_equal true, JSON.parse(block["metadata"])["placeholder"], type
      style = JSON.parse(found["paragraph_styles"].find { it["name"] == "logo" }["attributes"])
      assert_equal [ "center", 0.0, 0.0 ], style.values_at("text_align", "space_before", "space_after"), type
    end
  end

  test "a published sample has no LOGO box" do
    assert_nil sample_rows(@inside)["documents"].first["logo"]
    front = @ps.document_designs.create!(doc_type: "front_page")
    assert sample_rows(front)["paragraphs"].none? { it["block_type"] == "logo" }
  end

  test "no other page type has a logo" do
    assert_nil rows(@chapter)["documents"].first["logo"]
  end

  test "the engine draws the inside cover's and the front page's LOGO box" do
    designcraft_cli!
    [ @inside, @ps.document_designs.create!(doc_type: "front_page") ].each do |dd|
      assert_match K15_FILL, preview_pdf(dd, @ps).pages[0].contents, dd.doc_type
    end
  end

  test "without a publisher style the logo aligns as the body, as the engine's inside cover does" do
    @theme.base_paragraph_styles.where(name: "publisher").destroy_all
    body = @theme.base_paragraph_styles.find_or_initialize_by(name: "body")
    body.update!(text_align: "right")
    assert_equal "right", Design::LogoSpot.for(@inside.reload).align
    body.update!(text_align: "justify")
    assert_equal "left", Design::LogoSpot.for(@inside.reload).align
  end

  test "an alignment that is none of the four falls to the next style, then center" do
    @inside.set_style_fields!("publisher", "text_align" => "right")
    @inside.paragraph_styles.create!(name: "logo").update_column(:text_align, "middle")
    assert_equal "right", Design::LogoSpot.for(@inside.reload).align
    @inside.paragraph_styles.find_by!(name: "publisher").update_column(:text_align, "middle")
    assert_equal "center", Design::LogoSpot.for(@inside.reload).align
  end

  # Images plan C: book_write gives the book's logo file; the box, alignment and spacing are the same.
  test "with a path, the inside cover's unit logo is the file, no placeholder" do
    @inside.update!(logo_width: 30, logo_height: 12)
    @inside.set_style_fields!("logo", "text_align" => "right", "space_before" => "3")
    spot = Design::LogoSpot.for(@inside.reload)
    placeholder = spot.unit_logo
    real = spot.unit_logo(path: "/books/1/logo.png")
    assert_equal true, placeholder["placeholder"]
    refute real.key?("placeholder")
    assert_equal "/books/1/logo.png", real["path"]
    assert_equal placeholder.except("placeholder"), real.except("path")
    assert_empty DesignCraftRb::UnitSpec.logo_problems(real)
  end

  test "with a path, the cover's logo block is the file, no placeholder; its style is the same" do
    front = @ps.document_designs.create!(doc_type: "front_page", logo_width: 25)
    spot = Design::LogoSpot.for(front)
    cover = ->(**opts) { DesignCraftRb::UnitRows.new.tap { spot.add_to_cover(it, **opts) }.rows }
    placeholder = cover.call
    real = cover.call(path: "/books/1/logo.png")
    meta = ->(rows) { JSON.parse(rows["paragraphs"].find { it["block_type"] == "logo" }["metadata"]) }
    assert_equal true, meta.(placeholder)["placeholder"]
    refute meta.(real).key?("placeholder")
    assert_equal "/books/1/logo.png", meta.(real)["path"]
    assert_equal meta.(placeholder).except("placeholder"), meta.(real).except("path")
    assert_equal placeholder["paragraph_styles"], real["paragraph_styles"]
  end
end
