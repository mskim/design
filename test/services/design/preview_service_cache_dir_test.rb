require "test_helper"
require "designcraft_rb"

# A materialized (unsaved) design previews under its own cache folder (spec 2026-12-19 §6; the
# Materializer's preview-cache caveat): the caller names the design in cache_dir, the
# fingerprint keeps what the folder doesn't name, and older design.yml versions are pruned.
class Design::PreviewServiceCacheDirTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign
  DESIGN = {
    "kind" => "rules", "default_size" => "152x225",
    "theme" => { "base_body_font" => "NotoSerifKR-Regular", "base_body_font_size" => 9.5, "base_heading_font" => "NotoSansKR-Bold" },
    "page" => { "margins" => { "top" => 18.0, "bottom" => 28.0, "left" => 22.0, "right" => 22.0, "binding" => 3.0 }, "body_line_count" => 23 },
    "styles" => { "body" => { "font_size" => 9.5 }, "title" => { "font_size" => 24.0 } },
    "doc_types" => { "chapter" => {} }
  }.freeze

  setup do
    @root = "derived/test-#{SecureRandom.hex(4)}"
    resolved = BD::Resolver.new(BD::DesignFile.new(DESIGN), size: "210x297").call
    @m = Design::BookDesignFile::Materializer.new(resolved, name: "C", locale: "ko")
  end

  teardown { FileUtils.rm_rf(Rails.root.join("tmp/previews", @root)) }

  def dir(sha = "aaaaaaaaaaaa") = "#{@root}/210x297/chapter/#{sha}"

  # The layout and rasterizing stand in: one page, counted in `renders`.
  def service(renders, **opts)
    svc = Design::PreviewService.new(@m.document_design("chapter"), paper_size: @m.paper_size, **opts)
    svc.define_singleton_method(:render_with_designcraft) do |pdf|
      renders << pdf
      File.binwrite(pdf, "%PDF")
      [ { jpg_path: page_jpg_path(1), overlay_data: [] } ] # as the real one: the published page's path
    end
    svc.define_singleton_method(:convert_pdf_to_jpgs) do |_pdf, work|
      File.binwrite(File.join(work, "preview_1.jpg"), "jpg")
      1
    end
    svc
  end

  test "a materialized design renders into its folder, and a second service reads it back" do
    renders = []
    result = service(renders, cache_dir: dir).generate
    assert result[:success], result[:error]
    assert_equal Rails.root.join("tmp/previews", dir, "preview_1.jpg").to_s, result[:jpg_path].to_s
    assert_in_delta 297 * Design::PaperSize::MM2PT, result[:page_height], 0.01
    assert service(renders, cache_dir: dir).generate[:success]
    assert_equal 1, renders.size, "the second render is a cache hit"
  end

  test "another design.yml is another folder; print mode renders into a subfolder" do
    renders = []
    service(renders, cache_dir: dir).generate
    service(renders, cache_dir: dir("bbbbbbbbbbbb")).generate
    printed = service(renders, cache_dir: dir, print_mode: true).generate
    assert_equal 3, renders.size
    assert_equal Rails.root.join("tmp/previews", dir, "print", "preview_1.jpg").to_s, printed[:jpg_path].to_s
  end

  test "older design folders of the doc type go once idle; a fresh one stays" do
    parent = Rails.root.join("tmp/previews", @root, "210x297", "chapter")
    old = parent.join("000000000000")
    fresh = parent.join("111111111111")
    FileUtils.mkdir_p([ old, fresh ])
    File.utime(1.hour.ago.to_time, 1.hour.ago.to_time, old.to_s)
    service([], cache_dir: dir).generate
    refute File.exist?(old), "an idle old version is pruned"
    assert File.exist?(fresh), "a version touched within LIVE_TTL stays"
  end

  test "cache_dir must be relative, without .., of 2+ parts; an unsaved design needs one" do
    dd = @m.document_design("chapter")
    ps = @m.paper_size
    [ "/abs/x/y", "a/../b", "single" ].each do |bad|
      assert_raises(ArgumentError, bad) { Design::PreviewService.new(dd, paper_size: ps, cache_dir: bad) }
    end
    assert_raises(ArgumentError) { Design::PreviewService.new(dd, paper_size: ps).generate }
  end

  test "a saved design keeps dd_<id>; live and cache_dir together are refused" do
    theme = Design::Theme.create!(name: "PC #{SecureRandom.hex(3)}", locale: "ko")
    ps = theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    dd = ps.document_designs.create!(doc_type: "chapter")
    assert_equal Rails.root.join("tmp/previews/dd_#{dd.id}").to_s, Design::PreviewService.new(dd, paper_size: ps).send(:preview_dir).to_s
    assert_raises(ArgumentError) { Design::PreviewService.new(dd, paper_size: ps, live: true, cache_dir: dir) }
  end

  def designcraft_cli!
    DesignCraftRb::Client.find_cli
  rescue LoadError, DesignCraftRb::CliNotFound => e
    skip e.message
  end

  test "DesignCraft lays a materialized design out (no DB rows behind it)" do
    designcraft_cli!
    result = Design::PreviewService.new(@m.document_design("chapter"), paper_size: @m.paper_size, cache_dir: dir).generate
    assert result[:success], result[:error]
    assert File.exist?(result[:jpg_path])
  end
end
