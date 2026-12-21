require "test_helper"
require "designcraft_rb"

# fill!(pictures: false) (spec 2026-12-21 2b §4.2): book_write's baseline fills a scratch theme
# from the published design without attaching a picture or reading one; the references come from
# the resolved design instead.
class Design::BookDesignFileFillWithoutPicturesTest < ActiveSupport::TestCase
  include TestPictures

  BD = DesignCraftRb::BookDesign
  Pictures = Design::BookDesignFile::Pictures
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design") # title page, copyright, chapter

  setup do
    @source = Design::ThemeImportService.new(LEGACY).import!
    @page, @heading = png_bytes(8, 6), svg_bytes
    @ref, @heading_ref = BD::Images.ref(@page), BD::Images.ref(@heading)
  end

  def blank_theme = Design::Theme.create!(name: "NoPic #{SecureRandom.hex(3)}", locale: "ko")

  # The source's design, its chapter naming both pictures (fitted, at 60%).
  def design
    data = Design::BookDesignFile::DesignWriter.new(@source).to_h
    chapter = data["doc_types"]["chapter"]
    chapter["layout"] = (chapter["layout"] || {}).merge("heading_bg_image" => @heading_ref, "page_bg_image" => @ref,
                                                        "page_bg_fit" => "fit", "page_bg_opacity" => 60)
    BD::DesignFile.new(data)
  end

  def chapter_of(theme) = theme.default_paper_size.document_designs.find_by!(doc_type: "chapter")

  def written(theme) = Design::BookDesignFile::DesignWriter.new(theme.reload).to_h

  test "pictures: false writes the rows and attaches no picture, reading no image source" do
    theme = Design::BookDesignFile.fill!(blank_theme, design, images: ->(ref) { flunk "read #{ref}" }, pictures: false)
    chapter = chapter_of(theme)
    assert_not chapter.heading_bg_image.attached?
    assert_not chapter.page_bg_image.attached?
    assert_equal [ "fit", 60 ], [ chapter.page_bg_fit, chapter.page_bg_opacity ]
  end

  test "a design naming pictures needs no image source without pictures" do
    theme = Design::BookDesignFile.fill!(blank_theme, design, pictures: false)
    assert_empty Pictures.refs([ chapter_of(theme) ]).values.reduce(:merge)
  end

  test "the rows are the ones a fill with pictures writes, less the pictures" do
    with = written(Design::BookDesignFile.fill!(blank_theme, design, images: { @ref => @page, @heading_ref => @heading }))
    without = written(Design::BookDesignFile.fill!(blank_theme, design, pictures: false))
    with["doc_types"]["chapter"]["layout"].except!(*Pictures::KEYS)
    assert_equal with, without
  end

  test "a refill without pictures leaves the theme with none" do
    theme = Design::BookDesignFile.fill!(blank_theme, design, images: { @ref => @page, @heading_ref => @heading })
    assert chapter_of(theme).page_bg_image.attached?
    Design::BookDesignFile.fill!(theme, design, pictures: false)
    assert_not chapter_of(theme.reload).page_bg_image.attached?
  end
end
