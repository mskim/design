require "test_helper"
require "designcraft_rb"

# Spec 2026-12-21 §6: a JPEG or PNG under 300 dpi where it prints largest is a warning. Boxes as
# designcraft_rb places the pictures (decision 13); the numbers at A4, 595.28 × 841.89 pt:
#   fill 1000 × 1500 px over (w + 17) × (h + 17): 72 / max(612.28 / 1000, 858.89 / 1500) = 117 dpi
#   fill 2600 × 3700 px: 305 dpi, no warning
#   fit  2000 × 2828 px in w × h: 72 / min(595.28 / 2000, 841.89 / 2828) = 241 dpi
#   heading 100 × 100 px over (w + 8.5) wide: 72 / (603.78 / 100) = 11 dpi
class Design::ThemeCheckResolutionTest < ActiveSupport::TestCase
  include TestPictures

  BD = DesignCraftRb::BookDesign
  Resolution = Design::ThemeCheck::Resolution

  setup do
    @theme = Design::Theme.create!(name: "Res #{SecureRandom.hex(3)}", locale: "ko")
    @ps = @theme.paper_sizes.create!(size_name: "A4", local_name: "A4", width_mm: 210, height_mm: 297)
    @chapter = @ps.document_designs.create!(doc_type: "chapter")
  end

  # The draft materialized at `size` with its pictures (attach them first: the source is read here).
  def materializer(size = "210x297")
    design, = Design::ThemeCheck.written(@theme.reload)
    resolved = BD::Resolver.new(design, size: size).call
    Design::BookDesignFile::Materializer.new(resolved, name: @theme.name, locale: @theme.locale,
                                             images: Design::BookDesignFile::Pictures.of(@theme))
  end

  def materializers = { "210x297" => materializer }

  def warning(key, dpi)
    I18n.t("design.publishing.check.low_resolution", doc_type: "chapter", image: I18n.t("design.publishing.check.images.#{key}"), dpi: dpi, size: "210x297")
  end

  test "a full-page fill is measured over the page and its bleed; 300 dpi or more is no warning" do
    attach_picture!(@chapter, :page_bg_image, png_bytes(1000, 1500, header_only: true))
    assert_equal [ warning("page_bg_image", 117) ], Resolution.warnings(materializers)
    attach_picture!(@chapter, :page_bg_image, png_bytes(2600, 3700, header_only: true))
    assert_empty Resolution.warnings(materializers)
  end

  test "a fit is measured inside the page" do
    @chapter.update!(page_bg_fit: "fit")
    attach_picture!(@chapter, :page_bg_image, jpeg_header(2000, 2828))
    assert_equal [ warning("page_bg_image", 241) ], Resolution.warnings(materializers)
  end

  test "a heading image is measured over its band, and only when the heading is an image" do
    attach_picture!(@chapter, :heading_bg_image, png_bytes(100, 100, header_only: true))
    assert_empty Resolution.warnings(materializers)
    @chapter.update!(heading_bg_type: "image")
    assert_equal [ warning("heading_bg_image", 11) ], Resolution.warnings(materializers)
  end

  test "SVG and PDF are exempt" do
    attach_picture!(@chapter, :page_bg_image, svg_bytes)
    assert_empty Resolution.warnings(materializers)
  end

  test "measured at the largest size given" do
    attach_picture!(@chapter, :page_bg_image, png_bytes(1000, 1500, header_only: true)) # 189 dpi at 128x188, 117 at A4
    found = Resolution.warnings({ "128x188" => materializer("128x188"), "210x297" => materializer })
    assert_equal [ warning("page_bg_image", 117) ], found
  end
end
