require "test_helper"

# Spec 2026-12-19 §6: the design editor at a derived size shows the size's preview and inspector;
# the paragraph styles and the Page section edit the size, the rest is the default size's.
class Design::DocumentDesignsSizedTest < ActionDispatch::IntegrationTest
  A4 = "210x297"

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "ED #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @copyright = @ps.document_designs.create!(doc_type: "copyright")
    @foreword = @ps.document_designs.create!(doc_type: "foreword")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24)
  end

  def edit_path(dd = @chapter, **q) = design.edit_theme_paper_size_document_design_path(@theme, @ps, dd, **q)

  test "the editor at A4: the size's name, the note, its preview, its Page section; the layout read-only" do
    Design.config.locale_for = -> { :ko } # the request's locale: without it the Save check below passes vacuously
    I18n.with_locale(:ko) do
      get edit_path(size: A4)
      assert_response :success
      assert_select "h1", text: /A4/
      assert_select "[data-derived-size-note='#{A4}']"
      assert_select "turbo-frame#preview_frame[src=?]", design.preview_theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4)
      assert_select "[data-page-section][data-design--style-autosave-field-url-value=?]",
                    design.field_theme_paper_size_document_design_page_path(@theme, @ps, @chapter, size: A4)
      assert_select "input[name='document_design[heading_height_in_lines]'][disabled]"
      assert_select "button[type='submit']", text: I18n.t("design.shared.save"), count: 0
      assert_select "aside select[data-sidebar='size'] option[selected][value=?]", A4
    end
  end

  test "the typography list marks what A4 sets, links each style at A4, and adds no style" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "title", "font_size" => "40")
    get design.properties_panel_theme_paper_size_document_design_path(@theme, @ps, @chapter, tab: "typography", size: A4),
        headers: { "Turbo-Frame" => "properties_panel" }
    assert_response :success
    assert_select "[data-style-row='title'] [data-size-marker]"
    assert_select "a[href=?]", design.theme_paper_size_document_design_style_path(@theme, @ps, @chapter, "title", size: A4)
    assert_select "a[href$='/styles/new']", false
  end

  test "the toolbar names the size and switches doc type at it; the sample-content link keeps it" do
    get edit_path(size: A4)
    assert_select "a[href=?]", edit_path(@foreword, size: A4)
    assert_select "a[href=?]", design.edit_theme_sample_content_path(@theme, "chapter", return_to: @chapter.id, size: A4)
  end

  test "the tabs form at A4 posts with the size, and the server refuses it there" do
    get edit_path(size: A4)
    action = design.theme_paper_size_document_design_path(@theme, @ps, @chapter, size: A4)
    assert_select "form[action=?]", action
    patch action, params: { document_design: { heading_height_in_lines: "3" } }
    assert_response :forbidden
  end

  test "the Object section is the default size's" do
    patch design.field_theme_paper_size_document_design_object_path(@theme, @ps, @copyright, size: A4),
          params: { field: "text_box_grid_width", value: "5" }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :forbidden
  end

  test "at the default size the editor is as before" do
    get edit_path
    assert_response :success
    assert_select "[data-derived-size-note]", false
    assert_select "button[type='submit']", text: I18n.t("design.shared.save")
  end
end
