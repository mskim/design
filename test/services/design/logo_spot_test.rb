require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §4.2 (the logo) and §6 "Studio previews draw an empty logo spot as the grey LOGO
# box": the inside cover's unit logo and the cover's logo block, as placeholders, in previews only.
class Design::LogoSpotTest < ActiveSupport::TestCase
  MM = Design::PaperSize::MM2PT

  setup do
    @theme = Design::Theme.create!(name: "Logo #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @inside = @ps.document_designs.create!(doc_type: "inside_cover")
  end

  def designcraft_cli!
    DesignCraftRb::Client.find_cli
  rescue DesignCraftRb::CliNotFound => e
    skip e.message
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
      result = Design::PreviewService.new(dd, paper_size: @ps, live: true).generate
      assert result[:success], "#{dd.doc_type}: #{result[:error]}"
    end
  end
end
