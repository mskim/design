require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §6: a derived size has no rows. Its records come from the draft's design.yml
# resolved at the size and materialized; the inspector compares what the size sets with what the
# rules alone give it.
class Design::SizedViewTest < ActiveSupport::TestCase
  include TestPictures

  A4 = "210x297"
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  setup do
    @theme = Design::Theme.create!(name: "SV #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24, text_align: "center")
    @theme.base_paragraph_styles.create!(name: "body", font_size: 10)
  end

  def sized(key = A4) = Design::SizedView.for(@theme.reload, key)

  test "a derived size's designs show the draft's pictures" do
    bytes = png_bytes(8, 6)
    attach_picture!(@chapter, :page_bg_image, bytes)
    assert_equal bytes, File.binread(sized.document_design("chapter").picture_path("page_bg_image"))
  end

  test "a picture that can't be named is Unavailable, never a crash" do
    attach_picture!(@chapter, :page_bg_image, "not a picture")
    assert_raises(Design::SizedView::Unavailable) { sized.document_design("chapter") }
  end

  test "a named picture whose file is gone is Unavailable, naming it, never a crash" do
    ref = missing_picture!(@chapter, :page_bg_image)
    error = assert_raises(Design::SizedView::Unavailable) { sized.document_design("chapter") }
    assert_includes error.message, "#{ref}: its file is missing"
    assert_raises(Design::SizedView::Unavailable) { sized.paper_size }
  end

  test "a named picture whose bytes are not the ones its name says is Unavailable, naming it" do
    ref = lying_picture!(@chapter, :heading_bg_image)
    error = assert_raises(Design::SizedView::Unavailable) { sized.document_design("chapter") }
    assert_includes error.message, ref
  end

  test ".for: nil without a size or at the default size; a view for an offered size; NotOffered else" do
    assert_nil Design::SizedView.for(@theme, nil)
    assert_nil Design::SizedView.for(@theme, " ")
    assert_nil Design::SizedView.for(@theme, "152x225")
    assert_equal A4, sized.key
    assert_equal A4, sized("210.0x297").key
    assert_raises(Design::SizedView::NotOffered) { sized("297x210") }
    assert_raises(Design::SizedView::NotOffered) { sized("999x999") }
    assert_raises(Design::SizedView::NotOffered) { sized("A4") }
  end

  test "the size's records are the resolved design, unsaved" do
    view = sized
    assert view.paper_size.new_record?
    assert_equal [ 210, 297, 40 ], [ view.paper_size.width_mm.to_i, view.paper_size.height_mm.to_i, view.paper_size.body_line_count ]
    styles = view.document_design("chapter").merged_paragraph_styles.index_by(&:name)
    assert_equal 31.5, styles["title"].font_size.to_f, "a heading scales with the height (24 × 297/225, to 0.5 pt)"
    assert_equal 10.0, styles["body"].font_size.to_f, "a body element doesn't"
    I18n.with_locale(:ko) { assert_equal [ "A4", "신국판" ], [ view.label, view.default_label ] }
  end

  test "what this size sets wins; the base is the size by the rules alone" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "title", "font_size" => "40")
    view = sized
    assert_equal 40.0, view.resolved.styles("chapter")["title"]["font_size"]
    assert_equal 31.5, view.style_base("chapter").styles("chapter")["title"]["font_size"]

    state = view.style_state("chapter", "title")
    assert_equal [ "font_size" ], state[:changed_fields]
    assert_equal 40.0, state[:own].font_size.to_f
    assert_nil state[:own].text_align, "a field this size doesn't set is not its own"
    assert_equal 31.5, state[:parent_values]["font_size"]
    assert_equal "center", state[:parent_values]["text_align"]
    assert_equal [], state[:user_fields]
    assert_nil view.style_state("chapter", "body")[:own]
    assert_equal [ "title" ], view.overridden_styles("chapter")
  end

  test "a chapter-level override counts as inherited for another doc type" do
    @ps.document_designs.create!(doc_type: "foreword")
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "body", "font_size" => "11")
    view = sized
    assert_equal 11.0, view.resolved.styles("foreword")["body"]["font_size"]
    assert_equal 11.0, view.style_state("foreword", "body")[:parent_values]["font_size"]
    assert_equal 10.0, view.style_state("chapter", "body")[:parent_values]["font_size"]
  end

  test "the page base ignores a style override; a page override doesn't touch style bases" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "title", "font_size" => "40")
    assert_equal 23.8, sized.base_page("top_margin_mm")
    Design::SizeOverrides.new(@theme, A4).set_page!("top_margin_mm" => "30")
    assert_equal 31.5, sized.style_base("chapter").styles("chapter")["title"]["font_size"]
    assert_equal 23.8, sized.base_page("top_margin_mm")
  end

  test "a template theme's size stays offered while the base is read" do
    @theme.update_columns(kind: "template")
    Design::SizeOverrides.new(@theme.reload, A4).set_page!("body_line_count" => "38")
    view = sized
    assert_equal 38, view.page_override("body_line_count")
    assert_equal @ps.body_line_count, view.base_page("body_line_count"), "the template size has no rules to scale by"
    assert_nothing_raised { view.style_state("chapter", "title") }
  end

  test "the locale is part of the derived cache path" do
    ko = sized.preview_service("chapter").send(:preview_dir).to_s
    @theme.update_columns(locale: "en")
    assert_not_equal ko, sized.preview_service("chapter").send(:preview_dir).to_s
  end

  test "page values: what this size sets, and the rule" do
    Design::SizeOverrides.new(@theme, A4).set_page!("top_margin_mm" => "30")
    view = sized
    assert_equal 30.0, view.page_override("top_margin_mm")
    assert_nil view.page_override("bottom_margin_mm")
    assert_equal 23.8, view.base_page("top_margin_mm")
    assert_equal 40, view.base_page("body_line_count")
    assert_equal 30.0, view.paper_size.top_margin_mm.to_f
  end

  test "its previews are cached by theme, size, doc type and design.yml" do
    view = sized
    service = view.preview_service("chapter", print_mode: true)
    assert service.print_mode?
    expected = Rails.root.join("tmp/previews/derived/#{@theme.id}/ko/#{A4}/chapter/#{view.sha[0, 12]}/print").to_s
    assert_equal expected, service.send(:preview_dir).to_s
  end

  test "a draft whose design.yml can't be written is Unavailable" do
    @ps.update_column(:body_line_count, 5)
    assert_raises(Design::SizedView::Unavailable) { sized.resolved }
  end

  test "the LEGACY design (128x188) at A4" do
    legacy = Design::ThemeImportService.new(LEGACY).import!
    view = Design::SizedView.for(legacy, A4)
    assert_equal 40, view.paper_size.body_line_count
    assert view.document_design("chapter").paragraph_styles.any?
    assert_raises(Design::SizedView::NotOffered) { Design::SizedView.for(legacy, "297x210") }
  end
end
