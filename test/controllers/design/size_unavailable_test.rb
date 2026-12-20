require "test_helper"

# Spec 2026-12-19 §6: a draft that can't be resolved at a derived size (its design.yml is
# invalid). A page goes back to the default size saying why; a frame, an image or a write is a
# 422 — never the default size's content standing in for the size.
class Design::SizeUnavailableTest < ActionDispatch::IntegrationTest
  A4 = "210x297"

  setup do
    sign_in :david
    Design.config.locale_for = -> { :ko } # the request's locale (restored after each test)
    @theme = Design::Theme.create!(name: "SU #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24)
    @ps.update_column(:body_line_count, 5) # leaves no room for the heading: design.yml is invalid
  end

  def unavailable_prefix = I18n.with_locale(:ko) { I18n.t("design.sizes.unavailable", problems: "") }

  test "a page goes back to the default size, keeping its other params, saying why" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4, tab: "typography")
    assert_redirected_to design.edit_theme_paper_size_document_design_path(@theme, @ps, @chapter, tab: "typography")
    assert flash[:alert].start_with?(unavailable_prefix), flash[:alert]
  end

  test "the overview goes back to the default size" do
    get design.theme_path(@theme, size: A4)
    assert_redirected_to design.theme_path(@theme)
    assert flash[:alert].start_with?(unavailable_prefix)
  end

  test "a frame is a 422 saying why, never the default size's panel" do
    get design.theme_paper_size_document_design_style_path(@theme, @ps, @chapter, "title", size: A4),
        headers: { "Turbo-Frame" => "properties_panel" }
    assert_response :unprocessable_entity
    assert_select "turbo-frame#properties_panel", text: /#{Regexp.escape(unavailable_prefix)}/
    assert_select "#style-panel-content", false
  end

  test "the preview frame is a 422 saying why" do
    get design.preview_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4),
        headers: { "Turbo-Frame" => "preview_frame" }
    assert_response :unprocessable_entity
    assert_select "turbo-frame#preview_frame", text: /#{Regexp.escape(unavailable_prefix)}/
  end

  test "an image is a 422" do
    get design.preview_jpg_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4),
        headers: { "Accept" => "image/avif,image/webp,image/png,image/*,*/*;q=0.8" } # an <img>'s
    assert_response :unprocessable_entity
  end

  test "a write is a 422" do
    patch design.field_theme_paper_size_document_design_page_path(@theme, @ps, @chapter, size: A4),
          params: { field: "top_margin_mm", value: "20" }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :unprocessable_entity
    assert_includes response.body, unavailable_prefix
  end
end
