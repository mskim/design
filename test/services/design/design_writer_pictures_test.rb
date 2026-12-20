require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §4.2, §6 "Writing": each attached picture's reference in its page type's layout,
# from the default size's rows only (decision 1); a picture that can't be named makes the draft
# unwritable, everywhere the draft is written.
class Design::DesignWriterPicturesTest < ActiveSupport::TestCase
  include TestPictures

  BD = DesignCraftRb::BookDesign
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design") # default size 128x188

  setup do
    @theme = Design::ThemeImportService.new(LEGACY).import!
    @chapter = @theme.default_paper_size.document_designs.find_by!(doc_type: "chapter")
  end

  def written = Design::BookDesignFile::DesignWriter.new(@theme.reload).to_h

  def layout(doc_type = "chapter") = written.dig("doc_types", doc_type, "layout") || {} # no layout key when nothing differs

  test "a design without pictures writes no picture key" do
    refute_match(/bg_image|page_bg_/, Design::BookDesignFile::DesignWriter.new(@theme).to_yaml)
  end

  test "a picture attached and then removed leaves design.yml byte for byte as it was" do
    before = Design::BookDesignFile::DesignWriter.new(@theme.reload).to_yaml
    attach_picture!(@chapter, :page_bg_image, png_bytes(8, 6))
    refute_equal before, Design::BookDesignFile::DesignWriter.new(@theme.reload).to_yaml
    @chapter.reload.page_bg_image.purge
    assert_equal before, Design::BookDesignFile::DesignWriter.new(@theme.reload).to_yaml
  end

  test "each attached picture is written as its reference, after the columns, heading first" do
    heading, page = svg_bytes, png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, page)
    attach_picture!(@chapter, :heading_bg_image, heading)
    assert_equal({ "heading_bg_image" => BD::Images.ref(heading), "page_bg_image" => BD::Images.ref(page) },
                 layout.slice("heading_bg_image", "page_bg_image"))
    assert_equal %w[heading_bg_image page_bg_image], layout.keys.last(2)
    assert BD::DesignFile.new(written).doc_types.key?("chapter") # valid: DesignFile.new raises Invalid else
  end

  test "how a page background shows is written where it differs from the default" do
    attach_picture!(@chapter, :page_bg_image, png_bytes(8, 6))
    @chapter.update!(page_bg_pages: "every", page_bg_opacity: 70)
    assert_equal({ "page_bg_pages" => "every", "page_bg_opacity" => 70 }, layout.slice("page_bg_pages", "page_bg_fit", "page_bg_opacity"))
  end

  test "pictures come from the default size's rows only: a legacy second size's are not written" do
    other = @theme.paper_sizes.create!(size_name: "A4", width_mm: 210, height_mm: 297, allow_another_size: true)
    a4_chapter = other.document_designs.find_or_create_by!(doc_type: "chapter")
    attach_picture!(a4_chapter, :page_bg_image, png_bytes(8, 6))
    a4_chapter.update!(page_bg_fit: "fit")
    assert_nil layout["page_bg_image"]
    assert_nil layout["page_bg_fit"]
  end

  test "a size override never carries a picture key; the derived size has the design's pictures" do
    bytes = png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, bytes)
    Design::SizeOverrides.new(@theme, "210x297").set_style!("chapter", "body", "font_size" => "11")
    design = BD::DesignFile.new(written)
    refute_match(/bg_image|page_bg_/, design.size_overrides.to_yaml)
    assert_empty BD::Images.size_override_problems(design.size_overrides["210x297"], "size_overrides.210x297.")
    assert_equal BD::Images.ref(bytes), BD::Resolver.new(design, size: "210x297").call.layout("chapter")["page_bg_image"]
  end

  test "a picture that can't be named makes the design unwritable, naming it" do
    attach_picture!(@chapter, :page_bg_image, "not a picture".b)
    error = assert_raises(Design::BookDesignFile::Pictures::Unreadable) { written }
    assert_equal [ [ "chapter", "page_bg_image", "unreadable" ] ], error.problems
  end

  test "an unwritable draft has no design_sha256, no derived size and no size override edit" do
    attach_picture!(@chapter, :page_bg_image, "not a picture".b)
    assert_nil Design::ThemeCheck.design_sha256(@theme.reload)
    assert_raises(Design::SizedView::Unavailable) { Design::SizedView.for(@theme.reload, "210x297").paper_size }
    error = assert_raises(Design::SizeOverrides::Invalid) do
      Design::SizeOverrides.new(@theme.reload, "210x297").set_style!("chapter", "body", "font_size" => "11")
    end
    assert_match "chapter.page_bg_image", error.message
  end
end
