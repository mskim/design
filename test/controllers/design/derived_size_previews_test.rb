require "test_helper"

# Spec 2026-12-19 §6: a derived size's previews are its materialized design laid out by the
# unchanged PreviewService, cached by theme, size, doc type and design.yml sha.
class Design::DerivedSizePreviewsTest < ActionDispatch::IntegrationTest
  A4 = "210x297"
  STREAM = { "Accept" => "text/vnd.turbo-stream.html" }.freeze

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "DP #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @jpg = Rails.root.join("tmp/derived-preview-test-#{SecureRandom.hex(3)}.jpg").to_s
    File.binwrite(@jpg, "jpg")
  end

  teardown { FileUtils.rm_f(@jpg) }

  # PreviewService.new stood in: each call's document design and keywords land in `calls`.
  def stub_preview(calls)
    fake = Object.new
    jpg = @jpg
    fake.define_singleton_method(:generate) do
      { success: true, page_width: 595.0, page_height: 842.0, print_mode: false, error: nil, jpg_path: jpg,
        pages: [ { jpg_path: jpg, overlay_data: [] } ] }
    end
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **kw| calls << [ dd, kw ]; fake }
    yield
  ensure
    Design::PreviewService.define_singleton_method(:new, original) if original
  end

  test "the overview at a derived size previews each doc type's materialized design, cached by design" do
    calls = []
    stub_preview(calls) { get design.theme_path(@theme, size: A4) }
    assert_response :success
    dd, kw = calls.find { |d, _| d.doc_type == "chapter" }
    assert dd.new_record?, "a derived size has no rows"
    assert_equal 297, kw[:paper_size].height_mm.to_i
    assert_match %r{\Aderived/#{@theme.id}/ko/#{A4}/chapter/\h{12}\z}, kw[:cache_dir]
    assert_select "img[src=?]", design.preview_jpg_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4)
    assert_select "a[href=?]", design.edit_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4)
    assert_select "[data-derived-size-note='#{A4}']"
  end

  test "the overview at the default size is as before" do
    calls = []
    stub_preview(calls) { get design.theme_path(@theme) }
    _, kw = calls.find { |d, _| d.doc_type == "chapter" }
    assert_nil kw[:cache_dir]
    assert_select "[data-derived-size-note]", false
  end

  test "preview_jpg at a derived size serves the derived render" do
    calls = []
    stub_preview(calls) { get design.preview_jpg_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4, print: "1") }
    assert_response :success
    dd, kw = calls.last
    assert dd.new_record?
    assert_equal [ true, A4 ], [ kw[:print_mode], kw[:cache_dir].split("/")[3] ]
  end

  test "the preview frame at a derived size: the size's page, its jpg urls and style links carry the size" do
    calls = []
    stub_preview(calls) { get design.preview_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4) }
    assert_response :success
    assert_includes response.body, "size=#{A4}"
    _, kw = calls.last
    assert kw[:cache_dir]
    refute kw[:live]
  end

  test "a derived size on a legacy second size row, or one the theme doesn't offer, is a 404" do
    second = @theme.paper_sizes.create!(allow_another_size: true, size_name: "국판", width_mm: 148, height_mm: 210)
    dd = second.document_designs.create!(doc_type: "chapter")
    get design.preview_jpg_theme_paper_size_document_design_path(@theme, second, dd, size: A4)
    assert_response :not_found
    get design.preview_jpg_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: "297x210")
    assert_response :not_found
  end

  test "a layout save (the tabs form) at a derived size is refused" do
    patch design.theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4),
          params: { document_design: { heading_height_in_lines: 4 } }
    assert_response :forbidden
  end
end
