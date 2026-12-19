require "test_helper"

# Check's layout: each materialized size's samples laid out by DesignCraft with preflight on.
class Design::ThemeCheckLayoutTest < ActiveSupport::TestCase
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  def designcraft_cli!
    require "designcraft_rb"
    DesignCraftRb::Client.find_cli
  rescue LoadError, DesignCraftRb::CliNotFound => e
    skip e.message
  end

  test "the fixture Classic lays out at its own size and A4" do
    designcraft_cli!
    theme = Design::ThemeImportService.new(LEGACY).import!
    design = Design::BookDesignFile::DesignWriter.new(theme).design
    bd = DesignCraftRb::BookDesign
    materializers = %w[152x225 210x297].to_h do |size|
      [ size, Design::BookDesignFile::Materializer.new(bd::Resolver.new(design, size: size).call, name: theme.name, locale: theme.locale) ]
    end

    grid = Design::ThemeCheck::Layout.new.call(materializers)
    assert_equal %w[152x225 210x297], grid.keys
    chapter = grid.dig("210x297", "chapter")
    assert_operator chapter["pages"], :>=, 1
    assert_kind_of Array, chapter["errors"]
    refute grid["152x225"].key?("front_wing"), "cover panels are not laid out by Check"
  end
end
