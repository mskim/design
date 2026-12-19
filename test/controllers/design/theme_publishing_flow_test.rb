require "test_helper"
require "designcraft_rb"

# The studio's draft → check → publish (spec 2026-12-19 §6), on the theme page.
class Design::ThemePublishingFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  class CleanLayout
    def call(materializers, **) = materializers.transform_values { |m| m.document_designs.to_h { [ it.doc_type, { "pages" => 1, "errors" => [], "warnings" => [] } ] } }
  end

  setup do
    Design.config.authoring = true
    Design.config.published_dir = Dir.mktmpdir("published") # test_helper restores Design.config
    sign_in :david
    @theme = Design::ThemeImportService.new(LEGACY).import!
    @theme.update!(book_types: %w[novel])
    Design::ThemeCheck.layout = CleanLayout.new
    # The job's Check looks in DesignCraftRb.font_dir: give it every font the design names, so the
    # result doesn't depend on the machine's fonts.
    @fonts = Dir.mktmpdir("fonts")
    Design::BookDesignFile::DesignWriter.new(@theme).design.fonts.each { FileUtils.touch(File.join(@fonts, "#{it}.ttf")) }
    @font_env = ENV["DESIGNCRAFT_FONT_DIR"]
    ENV["DESIGNCRAFT_FONT_DIR"] = @fonts
  end

  teardown do
    Design::ThemeCheck.layout = nil
    ENV["DESIGNCRAFT_FONT_DIR"] = @font_env
    FileUtils.rm_rf([ @fonts, Design.published_dir ])
  end

  test "Check queues a job; the page shows it running, then its result" do
    assert_enqueued_with(job: Design::ThemeCheckJob) { post "/design/themes/#{@theme.id}/check" }
    assert_redirected_to "/design/themes/#{@theme.id}"
    assert_equal "queued", @theme.reload.check_result["status"]

    get "/design/themes/#{@theme.id}"
    assert_select "[data-check-status=running]"
    assert_select "meta[http-equiv=refresh]"

    perform_enqueued_jobs
    assert_equal "checked", @theme.reload.check_result["status"]
    get "/design/themes/#{@theme.id}"
    assert_select "[data-check-status=checked]"
    assert_select "table[data-check-grid] th", text: "210x297"
  end

  test "a failed check says so" do
    Design::ThemeCheck.layout = Class.new { def call(*, **) = raise("engine gone") }.new
    post "/design/themes/#{@theme.id}/check"
    perform_enqueued_jobs
    assert_equal "failed", @theme.reload.check_result["status"]
    get "/design/themes/#{@theme.id}"
    assert_select "[data-check-status=failed]", text: /engine gone/
  end

  test "a published design is not checked again" do
    @theme.update!(state: "published", published_at: Time.current, design_sha256: "x")
    post "/design/themes/#{@theme.id}/check"
    assert_response :forbidden
  end

  test "Publish queues the publish once the check is clean, and refuses before" do
    post "/design/themes/#{@theme.id}/publication"
    assert_redirected_to "/design/themes/#{@theme.id}"
    assert_equal I18n.t("design.publishing.refusal.not_checked"), flash[:alert]

    post "/design/themes/#{@theme.id}/check"
    perform_enqueued_jobs
    assert_enqueued_with(job: Design::ThemePublishJob) { post "/design/themes/#{@theme.id}/publication" }
    assert @theme.reload.check_result["publishing"]
  end

  test "once published, the page stops reloading itself" do
    post "/design/themes/#{@theme.id}/check"
    perform_enqueued_jobs
    writer = ->(theme, dir, _) { File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip") } }
    @theme.reload.update!(check_result: @theme.check_result.merge("publishing" => true))
    Design::ThemePublisher.new(@theme, writer: writer).publish!
    get "/design/themes/#{@theme.id}"
    assert_select "[data-publishing=published]"
    assert_select "meta[http-equiv=refresh]", count: 0
  end
end
