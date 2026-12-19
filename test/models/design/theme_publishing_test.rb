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

  test "a published design can't be moved back to draft" do
    theme = theme_at(152, 225, book_types: %w[novel])
    theme.update!(state: "published", published_at: Time.current, design_sha256: "abc")
    refute theme.update(state: "draft")
    assert theme.reload.published?
  end

  test "a new theme with no paper size yet takes any of book_write's book types" do
    theme = Design::Theme.new(name: "Picture", locale: "ko", book_types: %w[picture_book])
    assert theme.save, theme.errors.full_messages.to_sentence
    assert theme.update(book_types: %w[picture_book novel]), "no page to misfit"
  end

  test "book types are checked only when they change: an unrelated save never fails on them" do
    theme = theme_at(152, 225)
    theme.update_column(:book_types, %w[picture_book]) # say, a size changed under them
    assert theme.update(name: "Renamed"), theme.errors.full_messages.to_sentence
    refute theme.update(book_types: %w[picture_book essay])
  end

  test "the book types that misfit the design's page are named; none without a page" do
    theme = theme_at(152, 225)
    theme.update_column(:book_types, %w[novel picture_book]) # a size changed under them
    assert_equal %w[picture_book], theme.book_type_misfits
    theme.paper_sizes.first.update!(width_mm: 297, height_mm: 210)
    assert_equal %w[novel], theme.reload.book_type_misfits
    assert_equal [], Design::Theme.create!(name: "Sizeless", locale: "ko", book_types: %w[picture_book]).book_type_misfits
  end

  test "the published file is named after the theme in the published folder" do
    theme = Design::Theme.create!(name: "Classic", locale: "ko")
    assert_equal File.join(Design.published_dir, "classic-ko.book_design"), theme.published_path
  end
end
