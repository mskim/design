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

  test "a file of none of the four formats can't be named, read once while the engine takes the same formats" do
    blob = attach_picture!(@chapter, :page_bg_image, "GIF89a not one of the four".b).blob
    assert_raises(Images::UnknownFormat) { Pictures.ref(blob) }
    assert_equal [ "none", Images::FORMATS.join(",") ], blob.reload.metadata.values_at("image_format", "image_formats_checked")
    blob.service.delete(blob.key) # cached: the bytes are not read again
    assert_raises(Images::UnknownFormat) { Pictures.ref(blob.reload) }
    blob.update!(metadata: blob.metadata.merge("image_formats_checked" => "jpg,png")) # an engine that took other formats
    assert_raises(ActiveStorage::FileNotFoundError) { Pictures.ref(blob.reload) } # read again
  end

  test "the reference is read from the bytes as they stream, never the whole file at once" do
    bytes = "%PDF-1.4\n".b + ("x" * (3 * Images::SVG_SNIFF)).b
    blob = attach_picture!(@chapter, :page_bg_image, bytes).blob
    download = blob.method(:download)
    blob.define_singleton_method(:download) { |&chunk| chunk ? download.call(&chunk) : raise("read whole") }
    assert_equal Images.ref(bytes), Pictures.ref(blob)
  end

  test "a blob whose metadata names another picture never takes that picture's file" do
    real = png_bytes(7, 5)
    real_blob = attach_picture!(@chapter, :page_bg_image, real).blob
    target = Pictures.root.join(Images.ref(real))
    FileUtils.rm_f(target)
    other = @ps.document_designs.create!(doc_type: "title_page")
    liar = attach_picture!(other, :page_bg_image, png_bytes(9, 9)).blob
    liar.update!(metadata: liar.metadata.merge("sha256" => Digest::SHA256.hexdigest(real), "image_format" => "png"))

    assert_raises(Images::UnknownFormat) { Pictures.path(liar) }
    refute target.exist?
    assert_empty Dir.glob("#{target}.*.part")
    assert_equal [ nil, nil ], liar.reload.metadata.values_at("sha256", "image_format")
    assert_equal Images.ref(png_bytes(9, 9)), Pictures.ref(liar) # named again from its bytes
    assert_equal real, File.binread(Pictures.path(real_blob))
  end

  test "a blob whose metadata names a picture already copied is checked against that file, and never answered with it" do
    real = png_bytes(7, 5)
    real_blob = attach_picture!(@chapter, :page_bg_image, real).blob
    target = Pictures.path(real_blob)
    other = @ps.document_designs.create!(doc_type: "title_page")
    ref = lying_picture!(other, :page_bg_image, as: real)
    liar = other.page_bg_image.blob

    assert_equal Images.ref(real), ref
    assert_raises(Images::UnknownFormat) { Pictures.path(liar, ref) }
    assert_equal real, File.binread(target)
    assert_equal [ nil, nil ], liar.reload.metadata.values_at("sha256", "image_format")
  end

  test "the picture's file is named by its reference and holds its bytes" do
    bytes = svg_bytes
    blob = attach_picture!(@chapter, :heading_bg_image, bytes).blob
    path = Pictures.path(blob)
    assert_equal Rails.root.join("tmp", "design_pictures", Images.ref(bytes)).to_s, path
    assert_equal bytes, File.binread(path)
    copied = File.stat(path)
    blob.define_singleton_method(:download) { |*| raise "copied again" }
    assert_equal path, Pictures.path(blob)
    assert_equal [ copied.ino, copied.mtime ], File.stat(path).then { [ it.ino, it.mtime ] }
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

  test "refs with problems: collects what can't be named, and names the rest" do
    attach_picture!(@chapter, :page_bg_image, "not a picture".b)
    heading = attach_picture!(@chapter, :heading_bg_image, svg_bytes)
    problems = []
    refs = Pictures.refs([ @chapter ], problems: problems)
    assert_equal [ [ "chapter", "page_bg_image", "unreadable" ] ], problems
    assert_equal({ "heading_bg_image" => Pictures.ref(heading.blob) }, refs[@chapter])
  end

  test "the image source maps a reference to its file; any other reference is an Error" do
    bytes = png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, bytes)
    source = Pictures.of(@theme)
    assert_equal bytes, File.binread(source.call(Images.ref(bytes)))
    assert_raises(Design::BookDesignFile::Error) { source.call(Images.ref(svg_bytes)) }
  end

  test "the image source's picture whose file is gone, or whose bytes lie, is an Error naming it, every call" do
    missing = missing_picture!(@chapter, :page_bg_image)
    lying = lying_picture!(@chapter, :heading_bg_image)
    source = Pictures.of(@theme)
    2.times do
      assert_equal "#{missing}: its file is missing", assert_raises(Design::BookDesignFile::Error) { source.call(missing) }.message
      assert_match(/\A#{Regexp.escape(lying)}: /, assert_raises(Design::BookDesignFile::Error) { source.call(lying) }.message)
    end
  end

  test "a broken picture names the designs that hold it" do
    missing = missing_picture!(@chapter, :page_bg_image)
    error = assert_raises(Pictures::Broken) { Pictures.of(@theme).call(missing) }
    assert_equal [ [ "chapter", "page_bg_image" ] ], error.owners
    assert_equal "missing", error.reason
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

  test "share! gives the copy both pictures' blobs" do
    attach_picture!(@chapter, :heading_bg_image, png_bytes(4, 4))
    attach_picture!(@chapter, :page_bg_image, svg_bytes)
    copy = @ps.document_designs.create!(doc_type: "foreword")
    Pictures.share!(@chapter, copy)
    copy.reload
    assert_equal @chapter.heading_bg_image.blob, copy.heading_bg_image.blob
    assert_equal @chapter.page_bg_image.blob, copy.page_bg_image.blob
  end

  test "share! with no pictures attaches none" do
    copy = @ps.document_designs.create!(doc_type: "foreword")
    Pictures.share!(@chapter, copy)
    Pictures::KEYS.each { refute copy.reload.public_send(it).attached? }
  end

  test "share! raises when the copy can't take a picture" do
    attach_picture!(@chapter, :page_bg_image, png_bytes(4, 4))
    cover = @ps.document_designs.create!(doc_type: "front_page") # a cover piece takes no page background
    assert_raises(ActiveRecord::RecordInvalid) { Pictures.share!(@chapter, cover) }
  end
end
