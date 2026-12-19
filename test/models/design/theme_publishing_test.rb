require "test_helper"

# Spec 2026-12-19 §3, §6, D2: a theme is a draft or a published design; it declares the book
# types it is for; a published design never changes.
class Design::ThemePublishingTest < ActiveSupport::TestCase
  def theme_at(width, height, **attrs)
    theme = Design::Theme.create!(name: "T #{SecureRandom.hex(3)}", locale: "ko", **attrs)
    theme.paper_sizes.create!(size_name: "#{width}mmx#{height}mm", width_mm: width, height_mm: height)
    theme
  end

  test "a new theme is a rules draft for no book types yet" do
    theme = Design::Theme.create!(name: "Fresh", locale: "ko")
    assert_equal [ "rules", "draft", [], {} ], [ theme.kind, theme.state, theme.book_types, theme.size_overrides ]
    assert theme.draft?
    refute theme.published?
  end

  test "book types are book_write's, and they must fit the design's page" do
    theme = theme_at(152, 225)
    theme.book_types = %w[novel quiz_book_math]
    assert theme.valid?, theme.errors.full_messages.to_sentence

    theme.book_types = %w[comic]
    refute theme.valid?
    assert_includes theme.errors[:book_types].join, "comic"

    theme.book_types = %w[picture_book] # landscape A4 on a portrait page
    refute theme.valid?
    assert_includes theme.errors[:book_types].join, "picture_book"
  end

  test "a landscape design is for picture books" do
    theme = theme_at(297, 210)
    theme.book_types = %w[picture_book]
    assert theme.valid?
    theme.book_types = %w[novel]
    refute theme.valid?
  end

  test "kind and state are checked" do
    theme = theme_at(152, 225)
    theme.kind = "magazine"
    refute theme.valid?
    theme.kind = "template"
    theme.state = "archived"
    refute theme.valid?
  end

  test "a published design is never edited, even where system themes are" do
    Design.config.authoring = true
    theme = theme_at(152, 225, book_types: %w[novel])
    user = users(:david)
    assert theme.editable_by?(user)

    theme.update!(state: "published", published_at: Time.current, design_sha256: "abc")
    refute theme.editable_by?(user)
    refute theme.update(name: "Renamed")
    assert_includes theme.errors.full_messages.join, I18n.t("design.publishing.final")
  end

  test "the published file is named after the theme in the published folder" do
    theme = Design::Theme.create!(name: "Classic", locale: "ko")
    assert_equal File.join(Design.published_dir, "classic-ko.book_design"), theme.published_path
  end
end
