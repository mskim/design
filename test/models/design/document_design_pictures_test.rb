require "test_helper"
require "designcraft_rb"

# Images B (spec 2026-12-21 §4.2, §6 "Rows"): a page type's full-page background picture and how
# it shows; never on a cover piece.
class Design::DocumentDesignPicturesTest < ActiveSupport::TestCase
  include TestPictures

  COLUMNS = %w[page_bg_pages page_bg_fit page_bg_opacity].freeze

  setup do
    @theme = Design::Theme.create!(name: "Pic #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
  end

  test "a page background shows on the opening page, filling it, fully opaque, unless set" do
    assert_equal [ "opening", "fill", 100 ], [ @chapter.page_bg_pages, @chapter.page_bg_fit, @chapter.page_bg_opacity ]
    assert_equal({ pages: "opening", fit: "fill", opacity: 100 }, @chapter.page_background_settings)
    @chapter.update!(page_bg_pages: "every", page_bg_fit: "fit", page_bg_opacity: 40)
    assert_equal({ pages: "every", fit: "fit", opacity: 40 }, @chapter.reload.page_background_settings)
  end

  test "pages, fit and opacity take only their values" do
    refute @chapter.update(page_bg_pages: "odd")
    refute @chapter.update(page_bg_pages: "opening", page_bg_fit: "stretch")
    refute @chapter.update(page_bg_fit: "fill", page_bg_opacity: 101)
    refute @chapter.update(page_bg_opacity: 50.5)
    assert @chapter.update(page_bg_opacity: 0)
  end

  test "a page type takes a page background picture; a cover piece refuses one" do
    assert attach_picture!(@chapter, :page_bg_image, png_bytes(4, 4)).attached?
    Design::DocumentDesign::PAGE_BACKGROUND_EXCLUDED.each do |type|
      piece = @ps.document_designs.find_or_create_by!(doc_type: type)
      piece.page_bg_image = { io: StringIO.new(png_bytes(4, 4)), filename: "bg.png", content_type: "image/png" }
      refute piece.valid?, type
      assert piece.errors.of_kind?(:page_bg_image, :cover_piece), type
    end
  end

  test "the page background's rules are designcraft_rb's" do
    images = DesignCraftRb::BookDesign::Images
    assert_equal images::COVER_PIECES.sort, Design::DocumentDesign::PAGE_BACKGROUND_EXCLUDED.sort
    assert_equal images::PAGES, Design::DocumentDesign::PAGE_BG_PAGES
    assert_equal images::FITS, Design::DocumentDesign::PAGE_BG_FITS
  end

  # book_write before plan C's migration: the attributes are simply not there.
  test "a record without the page background columns reads the defaults and validates" do
    assert Design::DocumentDesign.page_background_columns?
    partial = Design::DocumentDesign.select(Design::DocumentDesign.column_names - COLUMNS).find(@chapter.id)
    assert_equal({ pages: "opening", fit: "fill", opacity: 100 }, partial.page_background_settings)
    assert partial.valid?
  end

  test "a paper size knows whether it is its theme's default" do
    assert @ps.default_size?
    other = @theme.paper_sizes.create!(size_name: "A4", width_mm: 210, height_mm: 297, allow_another_size: true)
    refute other.default_size?
    refute Design::Theme.new.paper_sizes.build(width_mm: 152, height_mm: 225).default_size?, "a derived size's unsaved paper size is not the default"
  end

  test "default_size? is asked once; an unsaved size is asked again once saved, and a reload asks again" do
    assert @ps.default_size?
    asked = 0
    counting = ->(*) { asked += 1 } # the query cache's answers too
    ActiveSupport::Notifications.subscribed(counting, "sql.active_record") { assert @ps.default_size? }
    assert_equal 0, asked

    theme = Design::Theme.create!(name: "Fresh #{SecureRandom.hex(3)}", locale: "ko")
    fresh = theme.paper_sizes.build(size_name: "신국판", width_mm: 152, height_mm: 225)
    refute fresh.default_size?
    fresh.save!
    assert fresh.default_size?, "the answer for an unsaved size is not kept"

    other = @theme.paper_sizes.create!(size_name: "A4", width_mm: 210, height_mm: 297, allow_another_size: true)
    refute other.default_size?
    away = Design::Theme.create!(name: "Away #{SecureRandom.hex(3)}", locale: "ko")
    Design::PaperSize.where(id: @ps.id).update_all(theme_id: away.id) # the default size leaves the theme
    assert other.reload.default_size?, "a reload asks again"
  end
end
