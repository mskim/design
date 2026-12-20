require "test_helper"

# Spec 2026-12-19 §6: at a derived size the panel shows the resolved style; a field the size sets
# is "A4만" with a reset, the others show the size's rule value as their placeholder.
class Design::StylePanelSizedTest < ActiveSupport::TestCase
  Content = Design::Views::ParagraphStyles::StylePanelContent
  A4 = "210x297"

  setup do
    @theme = Design::Theme.create!(name: "SPS #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24, text_align: "center")
    @theme.base_paragraph_styles.create!(name: "body", font_size: 10)
  end

  def sized = Design::SizedView.for(@theme.reload, A4)
  def content(name = "title", **opts) = Nokogiri::HTML.fragment(Content.new(document_design: @chapter, style_name: name, sized: sized, **opts).call)
  def field(doc, f) = doc.at_css("[data-style-field='#{f}']")
  def input(doc, f) = doc.at_css("input[name='paragraph_style[#{f}]']")

  test "a field the size doesn't set is empty, with the size's rule value as placeholder and source" do
    I18n.with_locale(:ko) do
      doc = content
      assert_equal "inherited", field(doc, "font_size")["data-state"]
      assert_nil input(doc, "font_size")["value"]
      assert_equal "31.5", input(doc, "font_size")["placeholder"]
      assert_equal "A4 규칙 값: 31.5pt", field(doc, "font_size")["title"]
    end
  end

  test "a field the size sets is size_only: its value, an amber dot, the reset, and the size's name" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "title", "font_size" => "40")
    I18n.with_locale(:ko) do
      doc = content
      wrapper = field(doc, "font_size")
      assert_equal [ "size_only", "A4만" ], [ wrapper["data-state"], wrapper["title"] ]
      assert_equal "40.0", input(doc, "font_size")["value"]
      assert wrapper.at_css("[data-dot].bg-amber-500")
      revert = wrapper.at_css("button[data-action='design--style-autosave#revert']")
      refute revert["disabled"]
      refute_includes revert["class"], "invisible"
    end
  end

  test "the scope line reads '<doc type> · A4만', and the default size's menu (revert all, push) is not there" do
    I18n.with_locale(:ko) do
      doc = content
      assert_equal "#{I18n.t('design.doc_types.chapter')} · A4만", doc.at_css("[data-scope]").text
      assert_nil doc.at_css("button[aria-label='#{I18n.t('design.style_panel.menu')}']")
    end
  end

  test "a 🔗 group the size sets is size_only, titled with the size's name" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "body", Design::ParagraphStyle::BORDER_THICKNESS_FIELDS.index_with("1"))
    I18n.with_locale(:ko) do
      row = content("body").at_css("[data-link-group='border_thickness']")
      assert_equal [ "size_only", "A4만" ], [ row["data-state"], row["title"] ]
    end
  end

  test "what the size sets marks the chip and its section in amber" do
    Design::SizeOverrides.new(@theme, A4).set_style!("chapter", "title", "font_size" => "40")
    doc = content
    assert doc.at_css("[data-changed-marker].text-amber-700")
    assert doc.at_css("[data-section] [data-section-dot].bg-amber-500")
    default = Nokogiri::HTML.fragment(Content.new(document_design: @chapter, style_name: "title").call)
    assert_nil default.at_css("[data-changed-marker].text-amber-700")
  end

  test "the default size's panel is unchanged (no size)" do
    doc = Nokogiri::HTML.fragment(Content.new(document_design: @chapter, style_name: "title").call)
    assert_equal I18n.t("design.style_panel.all_sizes"), doc.at_css("[data-scope]").text.split(" · ").last
  end

  test "StylePanel passes the size to its content" do
    c = Design::Views::ParagraphStyles::StylePanel.new(document_design: @chapter, style_name: "title", sized: sized,
          urls: { field: "/f?size=#{A4}", style: "/s", push: "/p", preview: "/v" }, back_url: "/b")
    c.define_singleton_method(:helpers) { Object.new.tap { |o| def o.form_authenticity_token = "t" } }
    doc = Nokogiri::HTML.fragment(c.call)
    assert_includes doc.at_css("[data-scope]").text, I18n.t("design.sizes.only", size: "A4")
  end
end
