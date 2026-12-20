require "test_helper"

# book_write's legacy doc type `forward` is `foreword` in the design file (designcraft_rb's
# DesignFile::DOC_TYPE_ALIASES), so at a derived size a `forward` row is the size's foreword.
class Design::SizedForwardDocTypeTest < ActionDispatch::IntegrationTest
  A4 = "210x297"
  STREAM = { "Accept" => "text/vnd.turbo-stream.html" }.freeze

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "FW #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "body", font_size: 10)
    @forward = @ps.document_designs.create!(doc_type: "forward")
  end

  def stub_preview(calls = [])
    fake = Object.new
    fake.define_singleton_method(:generate) do
      { success: true, page_width: 595.0, page_height: 842.0, print_mode: false, error: nil, jpg_path: "/tmp/p0.jpg",
        pages: [ { jpg_path: "/tmp/p0.jpg", overlay_data: [] } ] }
    end
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **kw| calls << [ dd, kw ]; fake }
    yield
  ensure
    Design::PreviewService.define_singleton_method(:new, original) if original
  end

  test "the overview at a derived size with a forward row" do
    stub_preview { get design.theme_path(@theme, size: A4) }
    assert_response :success
  end

  test "the overview at a derived size with both a forward and a foreword row" do
    @ps.document_designs.create!(doc_type: "foreword")
    stub_preview { get design.theme_path(@theme, size: A4) }
    assert_response :success
  end

  test "the editor, its panel and its preview for a forward row at a derived size" do
    calls = []
    stub_preview(calls) do
      get design.edit_theme_paper_size_document_design_path(@theme, @ps, @forward, size: A4)
      assert_response :success
      get design.properties_panel_theme_paper_size_document_design_path(@theme, @ps, @forward, tab: "typography", size: A4),
          headers: { "Turbo-Frame" => "properties_panel" }
      assert_response :success
      get design.preview_theme_paper_size_document_design_path(@theme, @ps, @forward, size: A4),
          headers: { "Turbo-Frame" => "preview_frame" }
      assert_response :success
    end
    assert_equal %w[foreword], calls.map { |dd, _| dd.doc_type }.uniq
  end

  test "a style edit at a derived size lands under doc_types.foreword and shows as the size's" do
    path = design.field_theme_paper_size_document_design_style_path(@theme, @ps, @forward, "body", size: A4)
    stub_preview { patch path, params: { field: "font_size", value: "13" }, headers: STREAM }
    assert_response :success
    overrides = @theme.reload.size_overrides[A4]["doc_types"]
    assert_equal({ "foreword" => { "styles" => { "body" => { "font_size" => 13.0 } } } }, overrides)
    assert_includes response.body, 'data-state="size_only"'
  end
end
