require "test_helper"

# Spec 2026-12-21 §6 "Studio": a heading image and, except on cover pieces, a full-page picture
# with its pages, fit and opacity; the four formats; remove boxes. Pictures are the whole design's:
# only the default size's designs take them (decision 1).
class Design::DocumentDesignsPicturesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TestPictures

  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "SP #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @dd = @ps.document_designs.create!(doc_type: "chapter")
  end

  def edit(dd = @dd, ps = @ps) = get(design.edit_theme_paper_size_document_design_path(@theme, ps, dd))

  def update(params, dd = @dd, ps = @ps) = patch(design.theme_paper_size_document_design_path(@theme, ps, dd), params: { document_design: params })

  def upload(bytes, name) = Rack::Test::UploadedFile.new(StringIO.new(bytes), "application/octet-stream", original_filename: name)

  # POST preview with the preview service stubbed; the live copy it was given.
  def live_preview(params)
    fake = Object.new
    def fake.generate = { success: true, jpg_path: "/tmp/x.jpg", overlay_data: [], page_width: 432.0, page_height: 648.0, error: nil }
    captured = nil
    original = Design::PreviewService.method(:new)
    Design::PreviewService.define_singleton_method(:new) { |dd, **| captured = dd; fake }
    post design.preview_theme_paper_size_document_design_path(@theme, @ps, @dd), params: { document_design: params },
         headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    captured
  ensure
    Design::PreviewService.define_singleton_method(:new, original)
  end

  test "a page type shows the full-page picture: upload, pages, fit, opacity; both uploads take the four formats" do
    edit
    assert_response :success
    accept = Design::BookDesignFile::Pictures::ACCEPT
    assert_select "input[type=file][name='document_design[page_bg_image]'][accept='#{accept}']"
    assert_select "input[type=file][name='document_design[heading_bg_image]'][accept='#{accept}']"
    assert_select "select[name='document_design[page_bg_pages]'] option[value=every]"
    assert_select "select[name='document_design[page_bg_fit]'] option[value=fit]"
    assert_select "[name='document_design[page_bg_opacity]']"
  end

  test "a cover piece has no full-page picture" do
    edit(@ps.document_designs.create!(doc_type: "front_page"))
    assert_select "[name='document_design[page_bg_image]']", count: 0
  end

  test "update attaches the full-page picture and saves how it shows" do
    bytes = png_bytes(8, 6)
    update(page_bg_image: upload(bytes, "bg.png"), page_bg_pages: "every", page_bg_fit: "fit", page_bg_opacity: 30)
    assert_response :redirect
    @dd.reload
    assert_equal bytes, @dd.page_bg_image.download
    assert_equal [ "every", "fit", 30 ], [ @dd.page_bg_pages, @dd.page_bg_fit, @dd.page_bg_opacity ]
  end

  test "a remove box takes the picture off, unless a new one comes in the same save" do
    attach_picture!(@dd, :page_bg_image, png_bytes(8, 6))
    attach_picture!(@dd, :heading_bg_image, svg_bytes)
    perform_enqueued_jobs do
      update(remove_page_bg_image: "1", remove_heading_bg_image: "1", heading_bg_image: upload(png_bytes(4, 4), "new.png"))
    end
    @dd.reload
    refute @dd.page_bg_image.attached?
    assert_equal png_bytes(4, 4), @dd.heading_bg_image.download
  end

  # The layout, a removed picture and the logo style are saved together: a logo style that can't be
  # saved leaves the layout as it was and the picture kept (its blob is purged only after commit).
  test "a logo style that can't be saved rolls the save back, and nothing is purged" do
    inside = @ps.document_designs.create!(doc_type: "inside_cover")
    attach_picture!(inside, :page_bg_image, png_bytes(8, 6))
    Design::DocumentDesign.alias_method :__real_set_style_fields!, :set_style_fields!
    Design::DocumentDesign.define_method(:set_style_fields!) { |*| raise ActiveRecord::RecordInvalid, Design::ParagraphStyle.new }
    assert_no_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      patch design.theme_paper_size_document_design_path(@theme, @ps, inside),
            params: { document_design: { logo_width: 30, remove_page_bg_image: "1" }, logo_style: { text_align: "right" } }
    end
    assert_response :unprocessable_entity
    inside.reload
    assert_nil inside.logo_width
    assert inside.page_bg_image.attached?
  ensure
    Design::DocumentDesign.alias_method :set_style_fields!, :__real_set_style_fields!
    Design::DocumentDesign.remove_method :__real_set_style_fields!
  end

  test "a file that is none of the four formats is kept, and the panel says Check will report it" do
    update(page_bg_image: upload("GIF89a".b, "bg.gif"))
    assert @dd.reload.page_bg_image.attached?
    edit
    assert_select "[data-picture-unreadable=page_bg_image]"
  end

  test "a save that fails shows no picture it never saved: no current file, no note, no remove box" do
    update(page_bg_image: upload("GIF89a".b, "bg.gif"), page_bg_opacity: 200)
    assert_response :unprocessable_entity
    refute @dd.reload.page_bg_image.attached?
    assert_select "input[type=file][name='document_design[page_bg_image]']"
    assert_select "p", text: I18n.t("design.properties_panel.current_image", filename: "bg.gif"), count: 0
    assert_select "[data-picture-unreadable]", count: 0
    assert_select "input[name='document_design[remove_page_bg_image]']", count: 0
  end

  test "a legacy theme's other size shows no picture controls and ignores picture params" do
    other = @theme.paper_sizes.create!(size_name: "A4", width_mm: 210, height_mm: 297, allow_another_size: true)
    a4 = other.document_designs.find_or_create_by!(doc_type: "chapter")
    edit(a4, other)
    assert_response :success
    assert_select "[name='document_design[page_bg_image]']", count: 0
    assert_select "[name='document_design[heading_bg_image]']", count: 0
    assert_select "[data-pictures-default-size]", minimum: 1
    update({ page_bg_image: upload(png_bytes(8, 6), "bg.png"), page_bg_fit: "fit", heading_height_in_lines: 4 }, a4, other)
    assert_response :redirect
    a4.reload
    refute a4.page_bg_image.attached?
    assert_equal [ "fill", 4 ], [ a4.page_bg_fit, a4.heading_height_in_lines ]
  end

  test "a host without the page background columns offers the upload only" do
    guard = Design::DocumentDesign.method(:page_background_columns?)
    Design::DocumentDesign.define_singleton_method(:page_background_columns?) { false }
    edit
    assert_select "input[name='document_design[page_bg_image]']"
    assert_select "[name='document_design[page_bg_fit]']", count: 0
    update(page_bg_fit: "fit")
    assert_equal "fill", @dd.reload.page_bg_fit
  ensure
    Design::DocumentDesign.define_singleton_method(:page_background_columns?, guard)
  end

  test "a live preview shows the saved picture as it would show, uploading nothing" do
    blob = attach_picture!(@dd, :page_bg_image, png_bytes(8, 6)).blob
    assert_no_difference -> { ActiveStorage::Blob.count } do
      copy = live_preview(page_bg_fit: "fit", page_bg_image: upload(svg_bytes, "new.svg"))
      assert_equal "fit", copy.page_bg_fit
      assert_equal blob, copy.page_bg_image.blob
    end
    assert_equal "fill", @dd.reload.page_bg_fit
  end

  test "a live preview with the remove box ticked shows no picture" do
    attach_picture!(@dd, :page_bg_image, png_bytes(8, 6))
    refute live_preview(remove_page_bg_image: "1").page_bg_image.attached?
  end
end
