require "test_helper"

# Spec 2026-12-19 §6: at a derived size the Page section writes the size's margins and line count
# into size_overrides[size]; the default size's rows don't change and nothing is exported.
class Design::DocumentDesignPagesSizedTest < ActionDispatch::IntegrationTest
  STREAM = { "Accept" => "text/vnd.turbo-stream.html" }.freeze
  A4 = "210x297"

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "PZ #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
  end

  def field_path = design.field_theme_paper_size_document_design_page_path(@theme, @ps, @chapter, size: A4)
  def page = @theme.reload.size_overrides.dig(A4, "page")

  def stub_preview
    fake = Object.new
    fake.define_singleton_method(:generate) do
      { success: true, page_width: 595.0, page_height: 842.0, error: nil, pages: [ { jpg_path: "/tmp/p0.jpg", overlay_data: [] } ] }
    end
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |*, **| fake }
    yield
  ensure
    Design::PreviewService.define_singleton_method(:new, original) if original
  end

  def no_export
    original = Design::ThemeDbExportService.method(:new)
    Design::ThemeDbExportService.define_singleton_method(:new) { |*| flunk "a derived size's edit exports nothing" }
    yield
  ensure
    Design::ThemeDbExportService.define_singleton_method(:new, original) if original
  end

  def stream_template(target)
    html = response.body[%r{<turbo-stream[^>]*target="#{target}"[^>]*><template>(.*?)</template></turbo-stream>}m, 1]
    assert html, "no #{target} stream"
    Nokogiri::HTML5.fragment(html)
  end

  test "a margin goes into size_overrides; the paper size row stays" do
    before = @ps.reload.top_margin_mm
    no_export { stub_preview { patch field_path, params: { field: "top_margin_mm", value: "30" }, headers: STREAM } }
    assert_response :success
    assert_equal({ "margins" => { "top" => 30.0 } }, page)
    assert_equal before, @ps.reload.top_margin_mm
    assert_equal "size_only", stream_template("page-section-content").at_css("[data-style-field='top_margin_mm']")["data-state"]
    assert_includes response.body, %(target="preview_frame")
  end

  test "the linked left/right pair, and the size's line count" do
    stub_preview do
      patch field_path, params: { values: { left_margin_mm: "28", right_margin_mm: "28" } }, headers: STREAM
      patch field_path, params: { field: "body_line_count", value: "38" }, headers: STREAM
    end
    assert_equal({ "margins" => { "left" => 28.0, "right" => 28.0 }, "body_line_count" => 38 }, page)
  end

  test "the rule's own value, a blank and DELETE clear the override" do
    stub_preview do
      patch field_path, params: { field: "top_margin_mm", value: "30" }, headers: STREAM
      patch field_path, params: { field: "top_margin_mm", value: "23.8" }, headers: STREAM
      assert_nil page
      patch field_path, params: { field: "body_line_count", value: "38" }, headers: STREAM
      patch field_path, params: { field: "body_line_count", value: "" }, headers: STREAM
      assert_nil page
      patch field_path, params: { field: "bottom_margin_mm", value: "40" }, headers: STREAM
      delete field_path, params: { field: "bottom_margin_mm" }, headers: STREAM
    end
    assert_response :success
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a value out of range or of the wrong kind is a 422 under its field; nothing is written" do
    stub_preview do
      { "5" => I18n.t("design.page_section.errors.out_of_range", min: 8, max: 100),
        "3.5" => I18n.t("design.page_section.errors.not_an_integer") }.each do |value, message|
        patch field_path, params: { field: "body_line_count", value: value }, headers: STREAM
        assert_response :unprocessable_entity
        assert_equal message, stream_template("page-section-content").at_css("[data-field-error='body_line_count']").text
      end
      patch field_path, params: { field: "top_margin_mm", value: "-1" }, headers: STREAM
      assert_response :unprocessable_entity
    end
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "margins leaving too little text block are a 422 with the default size's messages; nothing is written" do
    stub_preview do
      patch field_path, params: { field: "top_margin_mm", value: "270" }, headers: STREAM
      assert_response :unprocessable_entity
      assert_equal I18n.t("design.page_section.errors.too_short", min: Design::PaperSize::MIN_CONTENT_MM),
                   stream_template("page-section-content").at_css("[data-field-error='top_margin_mm']").text
      patch field_path, params: { values: { left_margin_mm: "95", right_margin_mm: "95" } }, headers: STREAM
      assert_response :unprocessable_entity
      assert_equal I18n.t("design.page_section.errors.too_narrow", min: Design::PaperSize::MIN_CONTENT_MM),
                   stream_template("page-section-content").at_css("[data-field-error='left_margin_mm']").text
    end
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "margins leaving a doc type's columns no width at the size are a 422 naming it" do
    @chapter.update_columns(column_count: 2, gutter: 200)
    stub_preview { patch field_path, params: { values: { left_margin_mm: "70", right_margin_mm: "70" } }, headers: STREAM }
    assert_response :unprocessable_entity
    assert_equal I18n.t("design.page_section.errors.columns_elsewhere", doc_types: I18n.t("design.doc_types.chapter")),
                 stream_template("page-section-content").at_css("[data-field-error='left_margin_mm']").text
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a line count not above the heading box is a 422; nothing is written" do
    @chapter.update_column(:heading_height_in_lines, 12)
    stub_preview { patch field_path, params: { field: "body_line_count", value: "10" }, headers: STREAM }
    assert_response :unprocessable_entity
    assert_equal I18n.t("design.page_section.errors.not_above_heading", lines: 12),
                 stream_template("page-section-content").at_css("[data-field-error='body_line_count']").text
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "columns and gutter are the default size's" do
    patch field_path, params: { field: "column_count", value: "2" }, headers: STREAM
    assert_response :forbidden
    patch field_path, params: { field: "gutter", value: "12" }, headers: STREAM
    assert_response :forbidden
  end

  test "the binding margin goes into margins.binding" do
    before = @ps.reload.binding_margin_mm
    stub_preview { patch field_path, params: { field: "binding_margin_mm", value: "9" }, headers: STREAM }
    assert_response :success
    assert_equal({ "margins" => { "binding" => 9.0 } }, page)
    assert_equal before, @ps.reload.binding_margin_mm
  end

  test "a published theme's page is final at a size too" do
    @theme.update!(state: "published", published_at: Time.current, design_sha256: "x")
    patch field_path, params: { field: "top_margin_mm", value: "30" }, headers: STREAM
    assert_response :forbidden
    delete field_path, params: { field: "top_margin_mm" }, headers: STREAM
    assert_response :forbidden
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a size the theme doesn't offer is a 404" do
    patch design.field_theme_paper_size_document_design_page_path(@theme, @ps, @chapter, size: "297x210"),
          params: { field: "top_margin_mm", value: "30" }, headers: STREAM
    assert_response :not_found
  end
end
