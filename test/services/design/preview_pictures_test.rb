require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §6 "Previews", §7: the preview unit carries the design's pictures as the engine
# reads them, a heading image as heading_background and a full-page picture as page_background.
class Design::PreviewPicturesTest < ActiveSupport::TestCase
  include TestPictures
  include TestPreviewPdf

  setup do
    @theme = Design::Theme.create!(name: "PPic #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
  end

  def designcraft_cli!
    DesignCraftRb::Client.find_cli
  rescue DesignCraftRb::CliNotFound => e
    skip e.message
  end

  def document_row(dd)
    out = DesignCraftRb::UnitRows.new
    Design::PreviewService.new(dd, paper_size: @ps).send(:populate_database, out)
    out.rows["documents"].first
  end

  test "a heading image is the unit's heading_background, at image_opacity, when the heading is an image" do
    bytes = png_bytes(30, 10)
    attach_picture!(@chapter, :heading_bg_image, bytes)
    assert_nil document_row(@chapter.reload)["heading_background"] # heading_bg_type is "color"
    @chapter.update!(heading_bg_type: "image", image_opacity: 40)
    band = document_row(@chapter)["heading_background"]
    assert_equal [ "image", 0.4 ], band.values_at("type", "opacity")
    assert_equal bytes, File.binread(band["path"])
  end

  test "a page background picture is the unit's page_background, with how it shows" do
    bytes = svg_bytes
    attach_picture!(@chapter, :page_bg_image, bytes)
    @chapter.update!(page_bg_pages: "every", page_bg_fit: "fit", page_bg_opacity: 25)
    background = document_row(@chapter)["page_background"]
    assert_equal [ "every", "fit", 0.25 ], background.values_at("pages", "fit", "opacity")
    assert_equal bytes, File.binread(background["path"])
    assert_empty DesignCraftRb::UnitSpec.page_background_problems(background)
  end

  test "a picture that can't be read is left out of the preview" do
    attach_picture!(@chapter, :page_bg_image, "not a picture".b)
    assert_nil document_row(@chapter.reload)["page_background"]
  end

  test "a picture_path of nil leaves a heading image and a page background out, without raising" do
    @chapter.update!(heading_bg_type: "image")
    attach_picture!(@chapter, :heading_bg_image, png_bytes(30, 10))
    attach_picture!(@chapter, :page_bg_image, png_bytes(30, 10))
    @chapter.reload
    @chapter.define_singleton_method(:picture_path) { |_key| nil }
    row = document_row(@chapter)
    assert_nil row["heading_background"]
    assert_nil row["page_background"]
  end

  test "the saved design's cache key names its pictures; the key is v6" do
    blob = attach_picture!(@chapter, :page_bg_image, png_bytes(8, 6)).blob
    service = Design::PreviewService.new(@chapter.reload, paper_size: @ps)
    assert_includes service.send(:cache_fingerprint_parts), blob.key
    assert service.send(:cache_fingerprint).start_with?("v6:")
  end

  test "the engine draws a chapter's page and heading pictures" do
    designcraft_cli!
    attach_picture!(@chapter, :page_bg_image, png_bytes(40, 60))
    attach_picture!(@chapter, :heading_bg_image, svg_bytes)
    @chapter.update!(heading_bg_type: "image", page_bg_pages: "every")
    page = preview_pdf(@chapter, @ps).pages[0]
    xobjects = page.resources[:XObject]&.each&.map { |_name, object| object }.to_a
    images = xobjects.select { it[:Subtype] == :Image }.map { [ it[:Width], it[:Height] ] }
    assert_includes images, [ 40, 60 ], "the page background picture, an image XObject on the first page"
    assert_includes page.contents, "0.8 0.2 0.2 rg", "the heading picture, the SVG's #c33 rect drawn as paths"
  end
end
