require "test_helper"
require "designcraft_rb"

# Stage 1a's acceptance (spec 2026-12-19 §10 "Round trip"): a theme written as design.yml, read
# back, resolved at its own size and materialized lays out exactly as the theme's rows do.
class Design::DesignFileRoundTripTest < ActiveSupport::TestCase
  include TestPictures
  BD = DesignCraftRb::BookDesign
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  # The rows PreviewService writes, styles by name. documents.paper_size is the size's label
  # (size_name, "신국판" or "152mmx225mm"), which the file doesn't carry and layout doesn't read.
  # `work_dir` is where wing placeholder images are written; both runs share one so the paths
  # recorded in the rows compare equal.
  def preview_rows(document_design, paper_size, work_dir)
    out = DesignCraftRb::UnitRows.new
    service = Design::PreviewService.new(document_design, paper_size: paper_size)
    service.instance_variable_set(:@work_dir, work_dir)
    service.send(:populate_database, out)
    rows = out.rows
    rows["paragraph_styles"] = rows["paragraph_styles"].sort_by { it["name"] }
    rows["documents"] = rows["documents"].map { it.except("paper_size") }
    rows
  end

  def assert_round_trip(theme)
    ps = theme.default_paper_size
    yaml = Design::BookDesignFile::DesignWriter.new(theme).to_yaml
    resolved = BD::Resolver.new(BD::DesignFile.parse(yaml)).call
    m = Design::BookDesignFile::Materializer.new(resolved, name: theme.name, locale: theme.locale,
                                                 images: Design::BookDesignFile::Pictures.of(theme))

    checked = ps.document_designs.to_a
    assert checked.any?
    Dir.mktmpdir do |work|
      checked.each do |dd|
        expected = preview_rows(dd, ps, work)
        actual = preview_rows(m.document_design(dd.doc_type), m.paper_size, work)
        %w[documents master_page paragraph_styles paragraphs header_footer_slots toc_items].each do |table|
          assert_equal expected[table], actual[table], "#{dd.doc_type}: #{table}"
        end
      end
    end
  end

  test "the fixture Classic round-trips through design.yml" do
    assert_round_trip(Design::ThemeImportService.new(LEGACY).import!)
  end

  test "a generated theme with every inner doc type round-trips" do
    theme = Design::Theme.create!(name: "RT #{SecureRandom.hex(3)}", locale: "ko", base_body_font: "NotoSerifKR-Regular",
                                  base_body_font_size: 10, base_heading_font: "NotoSansKR-Bold")
    ps = theme.paper_sizes.create!(size_name: "152mmx225mm", local_name: "신국판", width_mm: 152, height_mm: 225)
    (Design::DocumentDesign::SINGLE_PAGE_TYPES + Design::DocumentDesign::MULTI_PAGE_TYPES +
                 Design::DocumentDesign::COVER_PANEL_TYPES + %w[document_cover]).each do |doc_type|
      ps.document_designs.find_or_create_by!(doc_type: doc_type)
    end
    assert_round_trip(theme)
  end

  test "a theme's pictures preview the same from its rows and from design.yml" do
    theme = Design::Theme.create!(name: "RTP #{SecureRandom.hex(3)}", locale: "ko", base_body_font: "NotoSerifKR-Regular",
                                  base_body_font_size: 10, base_heading_font: "NotoSansKR-Bold")
    ps = theme.paper_sizes.create!(size_name: "152mmx225mm", local_name: "신국판", width_mm: 152, height_mm: 225)
    chapter = ps.document_designs.create!(doc_type: "chapter")
    title = ps.document_designs.create!(doc_type: "title_page")
    ps.document_designs.create!(doc_type: "inside_cover")
    attach_picture!(chapter, :heading_bg_image, png_bytes(30, 10))
    attach_picture!(chapter, :page_bg_image, svg_bytes)
    chapter.update!(heading_bg_type: "image", image_opacity: 70, page_bg_pages: "every")
    attach_picture!(title, :page_bg_image, png_bytes(12, 18))
    title.update!(page_bg_fit: "fit", page_bg_opacity: 50)

    assert_round_trip(theme)
    Dir.mktmpdir do |work|
      row = preview_rows(chapter.reload, ps, work)["documents"].first
      assert row["page_background"] && row["heading_background"], "the chapter's preview has both pictures"
    end
  end
end
