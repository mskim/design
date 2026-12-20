require "test_helper"

# Spec 2026-12-19 §6: at a derived size a doc type's paragraph style is edited into
# size_overrides[size].doc_types[doc_type].styles[name]; creating, destroying and pushing a style
# are the default size's.
class Design::DocumentDesignStylesSizedTest < ActionDispatch::IntegrationTest
  STREAM = { "Accept" => "text/vnd.turbo-stream.html" }.freeze
  A4 = "210x297"

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "SZ #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24, text_align: "center")
    @theme.base_paragraph_styles.create!(name: "body", font_size: 10)
  end

  def args(name = "title") = [ @theme, @ps, @chapter, name ]
  def field_path(name = "title", size: A4) = design.field_theme_paper_size_document_design_style_path(*args(name), size: size)
  def styles = @theme.reload.size_overrides.dig(A4, "doc_types", "chapter", "styles")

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

  def stream_template(target)
    html = response.body[%r{<turbo-stream[^>]*target="#{target}"[^>]*><template>(.*?)</template></turbo-stream>}m, 1]
    assert html, "no #{target} stream"
    Nokogiri::HTML5.fragment(html)
  end

  test "a field goes into size_overrides for this doc type; no row is written and nothing exported" do
    exported = false
    original = Design::ThemeDbExportService.method(:new)
    Design::ThemeDbExportService.define_singleton_method(:new) { |*a| exported = true; original.call(*a) }
    assert_no_difference -> { Design::ParagraphStyle.count } do
      stub_preview { patch field_path, params: { field: "font_size", value: "40" }, headers: STREAM }
    end
    Design::ThemeDbExportService.define_singleton_method(:new, original)
    assert_response :success
    refute exported
    assert_equal({ "title" => { "font_size" => 40.0 } }, styles)
    assert_equal "size_only", stream_template("style-panel-content").at_css("[data-style-field='font_size']")["data-state"]
  end

  test "the rule's own value, a blank and DELETE clear it" do
    stub_preview do
      patch field_path, params: { field: "font_size", value: "40" }, headers: STREAM
      patch field_path, params: { field: "font_size", value: "31.5" }, headers: STREAM
      assert_nil styles
      patch field_path, params: { field: "text_align", value: "left" }, headers: STREAM
      delete field_path, params: { field: "text_align" }, headers: STREAM
    end
    assert_response :success
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a 🔗 group is written and reverted together" do
    values = Design::ParagraphStyle::BORDER_THICKNESS_FIELDS.index_with("1")
    stub_preview do
      patch field_path("body"), params: { values: values }, headers: STREAM
      assert_equal values.transform_values(&:to_f), styles["body"]
      delete field_path("body"), params: { fields: values.keys }, headers: STREAM
    end
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a field and a 🔗 group at a size when the doc type has its own row of that name" do
    row = @chapter.paragraph_styles.create!(name: "title", font_size: 20)
    before = row.reload.attributes
    values = Design::ParagraphStyle::BORDER_THICKNESS_FIELDS.index_with("1")
    stub_preview do
      patch field_path, params: { field: "font_size", value: "40" }, headers: STREAM
      assert_response :success, response.body[/role="alert"[^<]*</]
      patch field_path, params: { values: values }, headers: STREAM
      assert_response :success
    end
    assert_equal({ "font_size" => 40.0 }.merge(values.transform_values(&:to_f)), styles["title"])
    assert_equal before, row.reload.attributes
  end

  test "a 🔗 group and the reverts at a size leave the doc type's own row as it is" do
    row = @chapter.paragraph_styles.create!(name: "body", font_size: 11, border_top_thickness: 2)
    before = row.reload.attributes
    values = Design::ParagraphStyle::BORDER_THICKNESS_FIELDS.index_with("1")
    stub_preview do
      patch field_path("body"), params: { values: values }, headers: STREAM
      patch field_path("body"), params: { field: "font_size", value: "12" }, headers: STREAM
      delete field_path("body"), params: { fields: values.keys }, headers: STREAM
      delete field_path("body"), params: { field: "font_size" }, headers: STREAM
    end
    assert_response :success
    assert_equal({}, @theme.reload.size_overrides)
    assert_equal before, row.reload.attributes
  end

  test "a published theme's styles are final at a size too" do
    @theme.update!(state: "published", published_at: Time.current, design_sha256: "x")
    patch field_path, params: { field: "font_size", value: "40" }, headers: STREAM
    assert_response :forbidden
    delete field_path, params: { field: "font_size" }, headers: STREAM
    assert_response :forbidden
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "a value the row takes but the design file refuses is a 422 that keeps what was typed" do
    original = Design::SizeOverrides.instance_method(:set_style!)
    Design::SizeOverrides.define_method(:set_style!) { |*| raise Design::SizeOverrides::Invalid, [ "nope" ] }
    stub_preview { patch field_path, params: { field: "font_size", value: "41" }, headers: STREAM }
    assert_response :unprocessable_entity
    content = stream_template("style-panel-content")
    assert_includes content.at_css("[data-field-error='font_size']").text, "nope"
    assert_equal "41", content.at_css("[data-style-field='font_size'] input[name='paragraph_style[font_size]']")["value"]
  ensure
    Design::SizeOverrides.define_method(:set_style!, original)
  end

  test "a value within the scaled tolerance of the size's rule clears the key" do
    stub_preview do
      patch field_path, params: { field: "font_size", value: "40" }, headers: STREAM
      patch field_path, params: { field: "font_size", value: "31.504" }, headers: STREAM
    end
    assert_response :success
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "an invalid value is a 422 under its field and writes nothing" do
    stub_preview { patch field_path, params: { field: "font_size", value: "-1" }, headers: STREAM }
    assert_response :unprocessable_entity
    assert stream_template("style-panel-content").at_css("[data-field-error='font_size']")
    assert_equal({}, @theme.reload.size_overrides)
  end

  test "creating, destroying and pushing a style are the default size's" do
    get design.new_theme_paper_size_document_design_style_path(@theme, @ps, @chapter, size: A4)
    assert_response :forbidden
    post design.theme_paper_size_document_design_styles_path(@theme, @ps, @chapter, size: A4), params: { name: "x" }, headers: STREAM
    assert_response :forbidden
    delete design.theme_paper_size_document_design_style_path(*args, size: A4), headers: STREAM
    assert_response :forbidden
    post design.push_theme_paper_size_document_design_style_path(*args, size: A4), headers: STREAM
    assert_response :forbidden
  end

  test "the full-page style editor at a derived size: its scope, its endpoints and the rail carry the size" do
    Design.config.locale_for = -> { :ko } # the request's locale (restored after each test)
    I18n.with_locale(:ko) do
      stub_preview { get design.theme_paper_size_document_design_style_path(*args, size: A4) }
      assert_response :success
      assert_select "[data-scope]", text: "#{I18n.t('design.doc_types.chapter')} · A4만"
      assert_select "form#style-panel-form[action=?]", field_path
      assert_select "turbo-frame#preview_frame[src*=?]", "size=#{A4}"
      assert_select "aside select[data-sidebar='size'] option[selected][value=?]", A4
    end
  end

  test "the embedded panel's back link and urls keep the size" do
    stub_preview { get design.theme_paper_size_document_design_style_path(*args, size: A4), headers: { "Turbo-Frame" => "properties_panel" } }
    assert_response :success
    assert_select "a[href=?]", design.properties_panel_theme_paper_size_document_design_path(@theme, @ps, @chapter, tab: "typography", size: A4)
  end
end
