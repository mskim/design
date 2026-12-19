require "test_helper"
require "designcraft_rb"

# designcraft_rb restates a few of the gem's rules (it has no Rails); these keep the two equal.
class Design::HouseRulesPinTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign

  test "scaled fields are the gem's" do
    assert_equal Design::ParagraphStyle::SCALED_FIELDS, BD::HouseRules::SCALED_FIELDS
  end

  test "title-page kinds, heading names and chapter-local fields are the gem's" do
    assert_equal Design::DocumentDesign::TITLE_PAGE_KINDS, BD::Resolver::TITLE_PAGE_KINDS
    assert_equal Design::DocumentDesign::HEADING_NAMES, BD::Resolver::HEADING_NAMES
    assert_equal Design::ParagraphStyle::CHAPTER_LOCAL_FIELDS, BD::Resolver::CHAPTER_LOCAL_FIELDS
  end

  test "every house size is a standard size" do
    standard = Design::PaperSize::STANDARD_SIZES.map { [ it[:width_mm], it[:height_mm] ] }
    BD::HouseRules::SIZES.each { assert_includes standard, [ it.width_mm, it.height_mm ] }
  end

  test "size keys are PaperSize.mm_label's" do
    [ [ 152, 225 ], [ 145.5, 210 ], [ 148.0, 210.0 ] ].each do |w, h|
      assert_equal "#{Design::PaperSize.mm_label(w)}x#{Design::PaperSize.mm_label(h)}", BD::HouseRules.size_key(w, h)
    end
  end

  test "every gem doc type is a designcraft_rb doc type" do
    assert_empty Design::DocumentDesign::ALL_DOC_TYPES - BD::DOC_TYPES
  end
end
