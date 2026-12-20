require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §3.2: the sizes a design offers (the studio's size select, Check and book_write's
# picker share Resolver.offered_sizes), and their labels (§3.1: names are labels only).
class Design::ThemeSizesTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign

  def theme_at(width, height, **attrs)
    theme = Design::Theme.create!(name: "TS #{SecureRandom.hex(3)}", locale: "ko", **attrs)
    theme.paper_sizes.create!(size_name: "#{width}mmx#{height}mm", width_mm: width, height_mm: height)
    theme
  end

  test "a rules design offers its default size first, then every house size of its orientation" do
    assert_equal %w[152x225 128x188 148x210 176x248 188x257 210x297], theme_at(152, 225).offered_size_keys
  end

  test "a size named in size_overrides is offered too; the list is the resolver's for the written design" do
    theme = theme_at(152, 225)
    theme.update!(size_overrides: { "150x220" => { "page" => { "body_line_count" => 22 } } })
    assert_equal "150x220", theme.offered_size_keys.last
    assert_equal BD::Resolver.offered_sizes(Design::ThemeCheck.written(theme).first), theme.offered_size_keys
  end

  test "a landscape design and a template design offer their own size only; no paper size, none" do
    assert_equal %w[297x210], theme_at(297, 210).offered_size_keys
    assert_equal %w[152x225], theme_at(152, 225, kind: "template").offered_size_keys
    assert_equal [], Design::Theme.create!(name: "Bare #{SecureRandom.hex(3)}", locale: "ko").offered_size_keys
  end

  test "size_overrides the file would refuse offer the default size only" do
    theme = theme_at(152, 225)
    theme.update_column(:size_overrides, { "A4" => {} })
    assert_equal %w[152x225], theme.offered_size_keys
  end

  test "a size key's label is the house table's name, else its dimensions" do
    I18n.with_locale(:ko) do
      assert_equal [ "신국판", "국판", "A4", "150x220" ], %w[152x225 148x210 210x297 150x220].map { Design::PaperSize.key_label(it) }
      assert_equal "신국판 (152x225mm)", Design::PaperSize.key_option_label("152x225")
      assert_equal "150x220mm", Design::PaperSize.key_option_label("150x220")
    end
    I18n.with_locale(:en) do
      assert_equal [ "152x225", "A5", "A4" ], %w[152x225 148x210 210x297].map { Design::PaperSize.key_label(it) }
      assert_equal "152x225mm", Design::PaperSize.key_option_label("152x225")
      assert_equal "A4 (210x297mm)", Design::PaperSize.key_option_label("210x297")
    end
  end
end
