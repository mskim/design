require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §6 "Check": design.yml written and validated, every offered size resolved
# and laid out (a stand-in layout here; ThemeCheck::Layout needs designcraft-cli).
class Design::ThemeCheckTest < ActiveSupport::TestCase
  include TestPictures

  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  # Every materialized design laid out as one clean page, unless `issues` names it ("size doc_type").
  class FakeLayout
    attr_reader :sizes, :font_dir

    def initialize(issues = {}) = @issues = issues

    def call(materializers, font_dir: nil)
      @sizes = materializers.keys
      @font_dir = font_dir
      materializers.to_h do |size, m|
        [ size, m.document_designs.to_h { |dd| [ dd.doc_type, { "pages" => 1, "errors" => Array(@issues["#{size} #{dd.doc_type}"]), "warnings" => [] } ] } ]
      end
    end
  end

  setup do
    @theme = Design::ThemeImportService.new(LEGACY).import!
    @theme.update!(book_types: %w[novel])
    @fonts = Dir.mktmpdir("fonts")
    Design::BookDesignFile::DesignWriter.new(@theme).design.fonts.each { FileUtils.touch(File.join(@fonts, "#{it}.ttf")) }
  end

  teardown { FileUtils.rm_rf(@fonts) }

  def check(layout: FakeLayout.new, font_dir: @fonts) = Design::ThemeCheck.new(@theme, layout: layout, font_dir: font_dir).call

  test "every size's materialized designs carry the draft's pictures" do
    bytes = png_bytes(8, 6)
    attach_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image, bytes)
    seen = {}
    layout = FakeLayout.new
    layout.define_singleton_method(:call) do |materializers, font_dir: nil|
      materializers.each { |size, m| seen[size] = m.document_design("chapter").picture_path("page_bg_image") }
      FakeLayout.new.call(materializers, font_dir: font_dir)
    end
    check(layout: layout)
    assert_includes seen.keys, "210x297"
    seen.each_value { assert_equal bytes, File.binread(it) }
  end

  test "a bad picture is reported by Check, never raised" do
    attach_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image, "not a picture")
    result = check
    assert result["errors"].any? { it.include?("page_bg_image") }, result["errors"].inspect
  end

  test "a named picture whose file is gone is reported by Check at each size, naming it, never raised" do
    ref = missing_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image)
    result = check
    assert_includes result["errors"], "210x297: #{ref}: its file is missing"
  end

  test "a named picture whose bytes are not the ones its name says is reported by Check, never raised" do
    ref = lying_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image)
    result = check
    assert result["errors"].any? { it.start_with?("210x297: #{ref}: ") }, result["errors"].inspect
  end

  test "a clean draft checks clean at every offered size, on the design it wrote" do
    layout = FakeLayout.new
    result = check(layout: layout)
    assert_equal "checked", result["status"]
    assert_equal [], result["errors"]
    assert_includes result["sizes"], "152x225"
    assert_includes result["sizes"], "210x297"
    assert_equal result["sizes"], layout.sizes
    assert_equal Design::ThemeCheck.design_sha256(@theme), result["design_sha256"]
    assert_equal 1, result.dig("grid", "210x297", "chapter", "pages")
  end

  def attach_image!(doc_type = "chapter")
    attach_picture!(@theme.document_designs.find_by!(doc_type: doc_type), :heading_bg_image, png_bytes(8, 6))
  end

  test "a design with an image is an error naming the doc type, until images can be published" do
    assert_empty check["errors"]
    attach_image!
    I18n.with_locale(:ko) { assert_includes check["errors"], I18n.t("design.publishing.check.images_not_yet", doc_type: "chapter") }
    I18n.with_locale(:en) { assert_includes check["errors"], I18n.t("design.publishing.check.images_not_yet", doc_type: "chapter") }
    assert_match(/chapter/, I18n.t("design.publishing.check.images_not_yet", doc_type: "chapter"))
  end

  test "a design for no book types is an error" do
    @theme.update!(book_types: [])
    assert_includes check["errors"], I18n.t("design.publishing.check.no_book_types")
  end

  # Book types are validated only when they change: a size changed under them is Check's to catch.
  test "book types that misfit the design's page are an error" do
    @theme.update_column(:book_types, %w[novel picture_book])
    assert_includes check["errors"], I18n.t("design.publishing.book_types_misfit", types: "picture_book", size: @theme.size_key)
  end

  test "a font the font folder lacks is a warning (layout falls back, spec §5.3); so is no font folder" do
    gone = Dir[File.join(@fonts, "*")].min
    FileUtils.rm(gone)
    assert_includes check["warnings"], I18n.t("design.publishing.check.missing_font", font: File.basename(gone, ".*"))
    assert_includes check(font_dir: nil)["warnings"], I18n.t("design.publishing.check.no_font_folder")
  end

  test "design.yml's own problems are errors, and nothing is laid out" do
    @theme.default_paper_size.update_column(:body_line_count, 5)
    layout = FakeLayout.new
    result = check(layout: layout)
    assert result["errors"].any? { it.include?("body_line_count") }
    assert_nil result["design_sha256"]
    assert_nil layout.sizes
  end

  test "a layout problem is reported with its size and doc type" do
    result = check(layout: FakeLayout.new("210x297 chapter" => [ "Text overset" ]))
    assert_includes result["errors"], "210x297 chapter: Text overset"
  end

  test "a doc type without a design is a warning" do
    @theme.default_paper_size.document_designs.find_by(doc_type: "copyright")&.destroy
    assert check["warnings"].any? { it.start_with?("copyright") }
  end

  test "the layout uses Check's font folder" do
    layout = FakeLayout.new
    check(layout: layout)
    assert_equal @fonts, layout.font_dir
  end

  test "a design with no chapter is an error, reported once" do
    @theme.default_paper_size.document_designs.find_by!(doc_type: "chapter").destroy
    result = check
    assert_includes result["errors"], I18n.t("design.publishing.check.no_chapter")
    assert_empty result["warnings"].grep(/\Achapter: /), "not also a no-design warning"
  end

  test "a design that fails to resolve at one size is an error for that size; the others are laid out" do
    bd = DesignCraftRb::BookDesign
    resolver_new = bd::Resolver.method(:new)
    bd::Resolver.singleton_class.define_method(:new) do |design, **options|
      raise bd::Resolver::Error, "no room" if options[:size] == "210x297"

      resolver_new.call(design, **options)
    end
    layout = FakeLayout.new
    result = check(layout: layout)
    assert_includes result["errors"], "210x297: no room"
    assert_includes layout.sizes, "152x225"
    refute_includes layout.sizes, "210x297"
  ensure
    bd::Resolver.singleton_class.remove_method(:new)
  end

  test "a theme with no paper size is an error, and has no design.yml to hash" do
    @theme.paper_sizes.destroy_all
    assert_raises(Design::BookDesignFile::DesignWriter::NoPaperSize) { Design::BookDesignFile::DesignWriter.new(@theme.reload) }
    result = check
    assert result["errors"].any? { it.include?("no paper size") }
    assert_nil result["design_sha256"]
    assert_nil Design::ThemeCheck.design_sha256(@theme)
  end

  test "Check validates and hashes the very design.yml the draft writes" do
    yaml = Design::BookDesignFile::DesignWriter.new(@theme).to_yaml
    design, sha = Design::ThemeCheck.written(@theme)
    assert_equal [ yaml, DesignCraftRb::BookDesign::DesignFile.sha256(yaml) ], [ design.to_yaml, sha ]
    assert_equal sha, Design::ThemeCheck.design_sha256(@theme)
    assert_equal sha, check["design_sha256"]
  end
end
