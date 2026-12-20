require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §5 "From a draft's rows": each attachment's reference, cached in its blob's
# metadata, and the image source that maps a reference back to a file.
class Design::BookDesignFilePicturesTest < ActiveSupport::TestCase
  include TestPictures

  Pictures = Design::BookDesignFile::Pictures
  Images = DesignCraftRb::BookDesign::Images

  setup do
    @theme = Design::Theme.create!(name: "Pics #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
  end

  test "a picture's reference is its bytes' SHA-256 and format, cached in the blob's metadata" do
    bytes = png_bytes(8, 6)
    blob = attach_picture!(@chapter, :page_bg_image, bytes).blob
    assert_equal Images.ref(bytes), Pictures.ref(blob)
    assert_equal [ Digest::SHA256.hexdigest(bytes), "png" ], blob.reload.metadata.values_at("sha256", "image_format")
  end

  test "the cached reference is read, not the bytes again" do
    blob = attach_picture!(@chapter, :page_bg_image, png_bytes(8, 6)).blob
    Pictures.ref(blob)
    blob.update!(metadata: blob.metadata.merge("sha256" => "0" * 64))
    assert_equal "images/#{'0' * 64}.png", Pictures.ref(blob.reload)
  end

  test "a file of none of the four formats can't be named, and that too is cached" do
    blob = attach_picture!(@chapter, :page_bg_image, "GIF89a not one of the four".b).blob
    assert_raises(Images::UnknownFormat) { Pictures.ref(blob) }
    assert_equal "none", blob.reload.metadata["image_format"]
    blob.service.delete(blob.key) # the cached answer needs no bytes
    assert_raises(Images::UnknownFormat) { Pictures.ref(blob) }
  end

  test "the picture's file is named by its reference and holds its bytes" do
    bytes = svg_bytes
    blob = attach_picture!(@chapter, :heading_bg_image, bytes).blob
    path = Pictures.path(blob)
    assert_equal Rails.root.join("tmp", "design_pictures", Images.ref(bytes)).to_s, path
    assert_equal bytes, File.binread(path)
    assert_equal path, Pictures.path(blob)
  end

  test "refs: each design's attached pictures, heading first" do
    heading, page = svg_bytes, png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, page)
    attach_picture!(@chapter, :heading_bg_image, heading)
    title = @ps.document_designs.create!(doc_type: "title_page")
    refs = Pictures.refs(@ps.document_designs.order(:id).to_a)
    assert_equal({ "heading_bg_image" => Images.ref(heading), "page_bg_image" => Images.ref(page) }, refs[@chapter])
    assert_equal %w[heading_bg_image page_bg_image], refs[@chapter].keys
    assert_equal({}, refs[title])
  end

  test "refs: Unreadable names every picture that can't be named, and why" do
    attach_picture!(@chapter, :page_bg_image, "not a picture".b)
    title = @ps.document_designs.create!(doc_type: "title_page")
    gone = attach_picture!(title, :page_bg_image, png_bytes(2, 2)).blob
    gone.service.delete(gone.key)
    error = assert_raises(Pictures::Unreadable) { Pictures.refs(@ps.document_designs.order(:id).to_a) }
    assert_equal [ [ "chapter", "page_bg_image", "unreadable" ], [ "title_page", "page_bg_image", "missing" ] ], error.problems
    assert_kind_of Design::BookDesignFile::DesignWriter::Unwritable, error
    assert_match "chapter.page_bg_image", error.message
  end

  test "the image source maps a reference to its file; any other reference is an Error" do
    bytes = png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, bytes)
    source = Pictures.of(@theme)
    assert_equal bytes, File.binread(source.call(Images.ref(bytes)))
    assert_raises(Design::BookDesignFile::Error) { source.call(Images.ref(svg_bytes)) }
  end

  test "picture_path: the picture's file; nil for none, or for one that can't be read" do
    assert_nil @chapter.picture_path("page_bg_image")
    bytes = png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, bytes)
    assert_equal bytes, File.binread(@chapter.picture_path("page_bg_image"))
    attach_picture!(@chapter, :heading_bg_image, "not a picture".b)
    assert_nil @chapter.picture_path(:heading_bg_image)
  end

  test "an unwritable design: no paper size, or a picture that can't be named" do
    writer = Design::BookDesignFile::DesignWriter
    assert_operator writer::NoPaperSize, :<, writer::Unwritable
    assert_operator writer::Unwritable, :<, ArgumentError
    assert_operator Pictures::Unreadable, :<, writer::Unwritable
  end
end
