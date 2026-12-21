require "test_helper"
require "designcraft_rb"

# BookDesignFile.fill! (stage 2a): a theme's rows replaced by a design.yml's, layered as written,
# at the design's default size; book_write fills a book's working copy with it.
class Design::BookDesignFileFillTest < ActiveSupport::TestCase
  include TestPictures
  BD = DesignCraftRb::BookDesign
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design") # default size 128x188
  REAL = "designs/classic-ko.design.yml" # book_write's published Classic, as book_design wrote it (2a Task 8b)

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
    target.update_columns(kind: "template", size_overrides: { "210x297" => { "page" => { "body_line_count" => 38 } } })
    name = target.name
    Design::BookDesignFile.fill!(target, design_of(source))
    assert_equal [ name, "ko", nil, "rules", {} ], [ target.name, target.locale, target.user_id, target.kind, target.size_overrides ]
  end

  test "a design without theme fonts fills the column defaults" do
    data = design_of(source).data.except("theme")
    target = blank_theme
    target.update!(base_body_font: "Other", base_body_font_size: 12, base_heading_font: "OtherBold")
    Design::BookDesignFile.fill!(target, BD::DesignFile.new(data))
    fields = Design::BookDesignFile::DesignWriter::THEME_FIELDS
    assert_equal Design::Theme.column_defaults.slice(*fields), target.attributes.slice(*fields)
  end

  test "a published theme is refused" do
    target = blank_theme
    target.update_columns(state: "published")
    err = assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(target, design_of(source)) }
    assert_match(/published/, err.message)
  end

  test "a failed fill leaves the theme's rows and the object as they were" do
    data = design_of(source).data
    data["doc_types"]["chapter"]["heading_elements"] = [ { "element_type" => "title" } ] # no style_name
    target = blank_theme
    target.paper_sizes.create!(size_name: "A4", local_name: "A4", width_mm: 210, height_mm: 297)
    target.update_columns(kind: "template")
    before = [ target.paper_sizes.count, target.base_paragraph_styles.count, target.table_styles.count ]
    assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(target, BD::DesignFile.new(data)) }
    assert_equal before, [ target.paper_sizes.count, target.base_paragraph_styles.count, target.table_styles.count ]
    assert_not target.changed?
    assert_equal "template", target.kind
  end

  def real_design = BD::DesignFile.parse(file_fixture(REAL).read)

  def written(theme) = Design::BookDesignFile::DesignWriter.new(theme.reload).to_yaml

  # { doc_type => { key => SHA-256 of the attached bytes } }, the designs with pictures only.
  def picture_digests(theme)
    theme.default_paper_size.document_designs.to_h do |dd|
      found = Design::BookDesignFile::Pictures::KEYS.select { dd.public_send(it).attached? }
      [ dd.doc_type, found.index_with { Digest::SHA256.hexdigest(dd.public_send(it).download) } ]
    end.reject { |_, found| found.empty? }
  end

  # Spec 2026-12-21 section 6 "Round trip": rows -> file -> rows -> file.
  test "the real Classic round-trips through rows: the same design.yml and design_sha256, no picture key" do
    first = Design::BookDesignFile.fill!(blank_theme, real_design)
    yaml = written(first)
    second = Design::BookDesignFile.fill!(blank_theme, BD::DesignFile.parse(yaml))
    assert_equal BD::DesignFile.sha256(yaml), BD::DesignFile.sha256(written(second))
    # Not page_bg_color: it is a colour, and the real toc has page_bg_color: "".
    refute_match(/bg_image|page_bg_(pages|fit|opacity)/, yaml)
  end

  test "with pictures added, the real Classic round-trips: the same design_sha256, the same pictures by SHA-256" do
    first = Design::BookDesignFile.fill!(blank_theme, real_design)
    designs = first.default_paper_size.document_designs
    chapter = designs.find_by!(doc_type: "chapter")
    attach_picture!(chapter, :heading_bg_image, png_bytes(30, 10))
    attach_picture!(chapter, :page_bg_image, svg_bytes)
    chapter.update!(heading_bg_type: "image")
    inside = designs.find_by!(doc_type: "inside_cover")
    attach_picture!(inside, :page_bg_image, png_bytes(12, 18))
    inside.update!(page_bg_pages: "every", page_bg_fit: "fit", page_bg_opacity: 60)
    yaml = written(first)

    second = Design::BookDesignFile.fill!(blank_theme, BD::DesignFile.parse(yaml), images: Design::BookDesignFile::Pictures.of(first))
    assert_equal BD::DesignFile.sha256(yaml), BD::DesignFile.sha256(written(second))
    assert_equal picture_digests(first), picture_digests(second)
    assert_equal 3, picture_digests(second).values.sum(&:size)
  end
end
