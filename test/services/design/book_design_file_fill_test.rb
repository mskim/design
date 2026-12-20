require "test_helper"
require "designcraft_rb"

# BookDesignFile.fill! (stage 2a): a theme's rows replaced by a design.yml's, layered as written,
# at the design's default size; book_write fills a book's working copy with it.
class Design::BookDesignFileFillTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design") # default size 128x188

  def source = @source ||= Design::ThemeImportService.new(LEGACY).import!

  def design_of(theme) = Design::BookDesignFile::DesignWriter.new(theme).design

  def blank_theme = Design::Theme.create!(name: "Fill #{SecureRandom.hex(3)}", locale: "ko")

  # The same design, resolution by resolution: page, theme fonts, and every doc type's styles,
  # layout, heading elements and table styles.
  def assert_same_design(expected, actual)
    a = BD::Resolver.new(expected).call
    b = BD::Resolver.new(actual).call
    assert_equal expected.default_size, actual.default_size
    assert_equal a.page, b.page
    assert_equal a.theme, b.theme
    assert_equal a.doc_types.sort, b.doc_types.sort
    a.doc_types.each do |type|
      assert_equal a.styles(type), b.styles(type), "#{type} styles"
      assert_equal a.layout(type), b.layout(type), "#{type} layout"
      assert_equal a.heading_elements(type), b.heading_elements(type), "#{type} heading elements"
      assert_equal a.table_styles(type), b.table_styles(type), "#{type} table styles"
    end
  end

  test "a theme filled from a design writes that design back" do
    target = blank_theme
    Design::BookDesignFile.fill!(target, design_of(source))
    assert_same_design design_of(source), design_of(target)
  end

  test "a design resolved at another size fills the rows at that size, its levels kept" do
    sized = BD::Resolver.new(design_of(source), size: "152x225").call.design
    target = blank_theme
    Design::BookDesignFile.fill!(target, sized)
    ps = target.paper_sizes.sole
    assert_equal [ 152, 225, "신국판", 23 ], [ ps.width_mm.to_i, ps.height_mm.to_i, ps.local_name, ps.body_line_count ]
    assert_same_design sized, design_of(target)
    assert_equal design_of(source).styles.keys.sort, target.base_paragraph_styles.pluck(:name).sort # theme level stays theme level
  end

  test "filling replaces every row the theme had" do
    target = blank_theme
    target.paper_sizes.create!(size_name: "A4", local_name: "A4", width_mm: 210, height_mm: 297)
    Design::BookDesignFile.fill!(target, design_of(source))
    assert_equal 1, target.paper_sizes.count
    assert_equal source.base_paragraph_styles.count, target.base_paragraph_styles.count
    assert_equal source.table_styles.count, target.table_styles.count
  end

  test "the theme keeps its name, locale and owner, and takes the design's kind and no size overrides" do
    target = blank_theme
    target.update_columns(size_overrides: { "210x297" => { "page" => { "body_line_count" => 38 } } })
    name = target.name
    Design::BookDesignFile.fill!(target, design_of(source))
    assert_equal [ name, "ko", nil, "rules", {} ], [ target.name, target.locale, target.user_id, target.kind, target.size_overrides ]
  end
end
