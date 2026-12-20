require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §4.2, §6: an edit at a derived size goes into theme.size_overrides[size], typed as
# design.yml carries it, validated as the whole design, without touching the default size.
class Design::SizeOverridesTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign
  A4 = "210x297"

  setup do
    @theme = Design::Theme.create!(name: "SO #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
    @theme.base_paragraph_styles.create!(name: "title", font_size: 24, text_align: "center")
  end

  def at(key = A4) = Design::SizeOverrides.new(@theme, key)
  def stored = @theme.reload.size_overrides

  test "a style field is written under its doc type and style, cast as design.yml carries it" do
    at.set_style!("chapter", "title", "font_size" => "40", "text_align" => " left ", "dropcap" => { "lines" => "3" })
    assert_equal({ A4 => { "doc_types" => { "chapter" => { "styles" => { "title" =>
                   { "font_size" => 40.0, "text_align" => "left", "dropcap" => { "lines" => 3 } } } } } } }, stored)
  end

  test "the default size's own key is refused" do
    assert_raises(ArgumentError) { Design::SizeOverrides.new(@theme, "152x225") }
  end

  test "a decimal style field that is not a number is invalid" do
    assert_raises(Design::SizeOverrides::Invalid) { at.set_style!("chapter", "title", "font_size" => "abc") }
    assert_empty stored.to_h
  end

  test "clearing a template theme's last field keeps its size named" do
    @theme.update_columns(kind: "template")
    at.set_page!("body_line_count" => "38")
    at.clear_page!(%w[body_line_count])
    assert_equal({ A4 => {} }, stored)
  end

  test "the key is canonical" do
    assert_equal A4, at("210.0x297").key
  end

  test "the default size's rows and theme.updated_at are left alone" do
    before = @theme.reload.updated_at
    travel 1.minute do
      assert_no_difference -> { Design::ParagraphStyle.count } do
        at.set_style!("chapter", "title", "font_size" => "40")
      end
    end
    assert_equal before, @theme.reload.updated_at
  end

  test "a nil or blank value clears the field, and the mappings it leaves empty go" do
    at.set_style!("chapter", "title", "font_size" => "40")
    at.set_style!("chapter", "title", "font_size" => "")
    assert_equal({}, stored)
    at.set_style!("chapter", "title", "font_size" => "40", "text_align" => "left")
    at.clear_style!("chapter", "title", %w[font_size])
    assert_equal({ "text_align" => "left" }, stored.dig(A4, "doc_types", "chapter", "styles", "title"))
  end

  test "page margins (as millimetres) and the size's line count" do
    at.set_page!("top_margin_mm" => "20", "binding_margin_mm" => "4.5", "body_line_count" => "38")
    assert_equal({ "margins" => { "top" => 20.0, "binding" => 4.5 }, "body_line_count" => 38 }, stored.dig(A4, "page"))
    at.clear_page!(%w[top_margin_mm binding_margin_mm])
    assert_equal({ "page" => { "body_line_count" => 38 } }, stored[A4])
  end

  test "the resolver sees it at that size only" do
    at.set_style!("chapter", "title", "font_size" => "40")
    design = Design::ThemeCheck.written(@theme).first
    assert_equal 40.0, BD::Resolver.new(design, size: A4).call.styles("chapter")["title"]["font_size"]
    assert_equal 24.0, BD::Resolver.new(design, size: "152x225").call.styles("chapter")["title"]["font_size"]
  end

  test "what the design file refuses is refused with its problems, and nothing is written" do
    error = assert_raises(Design::SizeOverrides::Invalid) { at.set_page!("body_line_count" => "5") }
    assert error.problems.any? { it.include?("body_line_count") }, error.problems.inspect
    assert_raises(Design::SizeOverrides::Invalid) { at.set_page!("top_margin_mm" => "-3") }
    assert_raises(Design::SizeOverrides::Invalid) { at.set_page!("body_line_count" => "3.5") }
    assert_equal({}, stored)
  end

  test "a published design is final" do
    @theme.update_columns(state: "published")
    error = assert_raises(Design::SizeOverrides::Invalid) { at.set_style!("chapter", "title", "font_size" => "40") }
    assert_equal [ I18n.t("design.publishing.final") ], error.problems
  end

  test "a write starts from the stored overrides, not a stale copy of the theme" do
    stale = Design::Theme.find(@theme.id)
    at.set_page!("top_margin_mm" => "20")
    Design::SizeOverrides.new(stale, A4).set_style!("chapter", "title", "font_size" => "40")
    assert_equal({ "margins" => { "top" => 20.0 } }, stored.dig(A4, "page"))
    assert_equal 40.0, stored.dig(A4, "doc_types", "chapter", "styles", "title", "font_size")
  end

  test "only style fields and page fields" do
    assert_raises(ArgumentError) { at.set_style!("chapter", "title", "korean_name" => "x") }
    assert_raises(ArgumentError) { at.set_page!("column_count" => "2") }
  end
end
