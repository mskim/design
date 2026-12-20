require "test_helper"

class Design::DocumentDesignsLivePreviewTest < ActionDispatch::IntegrationTest
  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "LP #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @dd = @ps.document_designs.create!(doc_type: "chapter")
  end

  test "POST preview replaces preview_frame and does NOT persist" do
    fake = Object.new
    def fake.generate = { success: true, jpg_path: "/tmp/x.jpg", overlay_data: [], page_width: 432.0, page_height: 648.0, error: nil }
    captured = nil
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **| captured = dd; fake }
    begin
      post design.preview_theme_paper_size_document_design_path(@theme, @ps, @dd),
           params: { document_design: { heading_height_in_lines: 4 } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    ensure
      Design::PreviewService.define_singleton_method(:new, original)
    end
    assert_response :success
    assert_includes response.media_type, "turbo-stream"
    assert_includes response.body, "preview_frame"
    assert_equal 4, captured.heading_height_in_lines # preview used the UNSAVED value
    assert_equal 6, @dd.reload.heading_height_in_lines # NOT persisted
  end

  test "writer forbidden from POST preview" do
    sign_in :kevin
    post design.preview_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :forbidden
  end

  test "GET preview (C3a lazy) still renders" do
    fake = Object.new
    def fake.generate = { success: true, jpg_path: "/tmp/x.jpg", overlay_data: [], page_width: 432.0, page_height: 648.0, error: nil }
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **| fake }
    begin
      get design.preview_theme_paper_size_document_design_path(@theme, @ps, @dd)
    ensure
      Design::PreviewService.define_singleton_method(:new, original)
    end
    assert_response :success
    assert_includes response.body, "preview_frame"
  end

  test "the live preview copy keeps the doc type's own paragraph-style rows (chapter and another doc type)" do
    @dd.paragraph_styles.create!(name: "body", font_size: 12.5)
    foreword = @ps.document_designs.create!(doc_type: "foreword")
    foreword.paragraph_styles.create!(name: "body", space_before: 6)
    fake = Object.new
    def fake.generate = { success: true, jpg_path: "/tmp/x.jpg", overlay_data: [], page_width: 432.0, page_height: 648.0, error: nil }
    captured = []
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **| captured << dd; fake }
    begin
      [ @dd, foreword ].each do |dd|
        post design.preview_theme_paper_size_document_design_path(@theme, @ps, dd),
             params: { document_design: { heading_height_in_lines: 4 } }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
        assert_response :success
      end
    ensure
      Design::PreviewService.define_singleton_method(:new, original)
    end
    chapter_body = captured.first.merged_paragraph_styles.find { it.name == "body" }
    assert_equal 12.5, chapter_body.font_size.to_f, "the chapter copy's own body row"
    foreword_body = captured.last.merged_paragraph_styles.find { it.name == "body" }
    assert_equal 6.0, foreword_body.space_before.to_f, "the foreword copy's own body row"
  end
end
