require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §5 "Attachments when filling": fill! attaches each picture a design names, from
# an image source, as a blob of its own; a refill purges only the old rows' blobs; a reference with
# no source raises.
class Design::BookDesignFileFillPicturesTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TestPictures

  BD = DesignCraftRb::BookDesign
  Pictures = Design::BookDesignFile::Pictures
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design") # title page, copyright, chapter

  setup do
    @source = Design::ThemeImportService.new(LEGACY).import!
    @page, @heading = png_bytes(8, 6), svg_bytes
    @ref, @heading_ref = BD::Images.ref(@page), BD::Images.ref(@heading)
  end

  def blank_theme = Design::Theme.create!(name: "FillPic #{SecureRandom.hex(3)}", locale: "ko")

  # The source's design, its chapter naming both pictures (fitted) and its title page the page one.
  def design
    data = Design::BookDesignFile::DesignWriter.new(@source).to_h
    chapter = data["doc_types"]["chapter"]
    chapter["layout"] = (chapter["layout"] || {}).merge("heading_bg_image" => @heading_ref, "page_bg_image" => @ref, "page_bg_fit" => "fit")
    title = data["doc_types"]["title_page"]
    title["layout"] = (title["layout"] || {}).merge("page_bg_image" => @ref)
    BD::DesignFile.new(data)
  end

  def images = { @ref => @page, @heading_ref => @heading }

  def design_of(theme, doc_type) = theme.default_paper_size.document_designs.find_by!(doc_type: doc_type)

  test "fill! attaches each picture the design names, from {ref => bytes}" do
    theme = Design::BookDesignFile.fill!(blank_theme, design, images: images)
    chapter = design_of(theme, "chapter")
    page = chapter.page_bg_image
    assert_equal @page, page.download
    assert_equal [ File.basename(@ref), "image/png" ], [ page.filename.to_s, page.content_type ]
    assert_equal [ Digest::SHA256.hexdigest(@page), "png" ], page.blob.metadata.values_at("sha256", "image_format")
    assert_equal @ref, Pictures.ref(page.blob)
    assert_equal @heading, chapter.heading_bg_image.download
    assert_equal "fit", chapter.page_bg_fit
  end

  test "fill! takes an image source too: a reference → a file's path" do
    dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(dir, "images"))
    images.each { |ref, bytes| File.binwrite(File.join(dir, ref), bytes) }
    theme = Design::BookDesignFile.fill!(blank_theme, design, images: ->(ref) { File.join(dir, ref) })
    assert_equal @page, design_of(theme, "title_page").page_bg_image.download
  ensure
    FileUtils.rm_rf(dir)
  end

  test "every attachment is a blob of its own, never shared" do
    first = Design::BookDesignFile.fill!(blank_theme, design, images: images)
    second = Design::BookDesignFile.fill!(blank_theme, design, images: images)
    blobs = [ design_of(first, "chapter"), design_of(first, "title_page"), design_of(second, "chapter") ].map { it.page_bg_image.blob_id }
    assert_equal 3, blobs.uniq.size
  end

  test "a refill purges only the old rows' blobs" do
    theme = Design::BookDesignFile.fill!(blank_theme, design, images: images)
    other = Design::BookDesignFile.fill!(blank_theme, design, images: images)
    old = design_of(theme, "chapter").page_bg_image.blob
    perform_enqueued_jobs { Design::BookDesignFile.fill!(theme, design, images: images) }
    refute ActiveStorage::Blob.exists?(old.id)
    assert_equal @page, design_of(theme.reload, "chapter").page_bg_image.download
    assert_equal @page, design_of(other.reload, "chapter").page_bg_image.download
  end

  test "a design naming a picture with no image source raises, and the theme keeps its rows" do
    theme = Design::BookDesignFile.fill!(blank_theme, Design::BookDesignFile::DesignWriter.new(@source).design)
    before = theme.default_paper_size.id
    error = assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(theme, design) }
    assert_match %r{images/\h{64}\.(png|svg): a picture with no image source}, error.message
    assert_equal before, theme.reload.default_paper_size.id
  end

  test "bytes that don't match their reference are refused" do
    fill = ->(images) { assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(blank_theme, design, images: images) } }
    assert_equal "#{@ref}: a SVG named .png", fill.({ @ref => @heading, @heading_ref => @heading }).message
    assert_equal "#{@ref}: its bytes do not hash to its name", fill.({ @ref => png_bytes(9, 6), @heading_ref => @heading }).message
    assert_equal "#{@ref}: missing", fill.({ @heading_ref => @heading }).message
  end

  test "an image source that raises is a BookDesignFile::Error naming the reference" do
    source = ->(ref) { raise BD::Package::Invalid.new("sample.book_design", [ "#{File.basename(ref)} is unsafe" ]) }
    error = assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(blank_theme, design, images: source) }
    assert_match %r{\Aimages/\h{64}\.(png|svg): }, error.message
    assert_match "is unsafe", error.message
  end

  test "the draft's image source with a picture whose file is gone is an Error naming it" do
    ref = missing_picture!(design_of(@source, "chapter"), :page_bg_image)
    written = Design::BookDesignFile::DesignWriter.new(@source).design
    error = assert_raises(Design::BookDesignFile::Error) do
      Design::BookDesignFile.fill!(blank_theme, written, images: Pictures.of(@source))
    end
    assert_equal "#{ref}: its file is missing", error.message
  end

  # Each record create! makes through `proxy` (an association of one record) is passed to the block.
  def on_create(proxy, &block)
    proxy.singleton_class.prepend(Module.new { define_method(:create!) { |*args, **opts, &b| super(*args, **opts, &b).tap(&block) } })
  end

  test "a picture the row can't save is an Error, never dropped" do
    refuse = Module.new do
      def valid?(context = nil)
        return super if attachment_changes.empty?

        errors.add(:base, "Pictures are refused")
        false
      end
    end
    theme = blank_theme # only this theme's new design rows refuse pictures
    on_create(theme.paper_sizes) { |paper_size| on_create(paper_size.document_designs) { it.extend(refuse) } }
    error = assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(theme, design, images: images) }
    assert_match(/\A\w+\.(heading_bg_image|page_bg_image): /, error.message)
    assert_match "Pictures are refused", error.message
  end
end
