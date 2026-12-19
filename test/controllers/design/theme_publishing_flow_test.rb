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
    assert_select "[data-controller~='design--reload']"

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
    writer = ->(theme, dir, _, _) { File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip") } }
    @theme.reload.update!(check_result: @theme.check_result.merge("publishing" => true))
    Design::ThemePublisher.new(@theme, writer: writer).publish!
    get "/design/themes/#{@theme.id}"
    assert_select "[data-publishing=published]"
    assert_select "[data-controller~='design--reload']", count: 0
  end

  def check!
    post "/design/themes/#{@theme.id}/check"
    perform_enqueued_jobs
    @theme.reload
  end

  def published!
    @theme.update!(state: "published", published_at: Time.zone.local(2026, 12, 20, 10), design_sha256: "x")
  end

  test "a published design's page renders in Korean" do
    Design.config.locale_for = -> { :ko }
    published!
    get "/design/themes/#{@theme.id}"
    assert_response :success
    assert_select "[data-publishing=published]", text: /2026-12-20/
    assert_select "[data-publishing=published]", text: /#{I18n.t("design.publishing.state.published", locale: :ko)}/
  end

  test "a check or publish queued more than 15 minutes ago is stale: no reload, Check and Publish offered" do
    check!
    @theme.update_columns(check_result: @theme.check_result.merge("status" => "checking", "queued_at" => 16.minutes.ago.iso8601))
    get "/design/themes/#{@theme.id}"
    assert_select "[data-controller~='design--reload']", count: 0
    assert_select "form[action$='/check'] button", text: I18n.t("design.publishing.run_check")

    @theme.update_columns(check_result: @theme.check_result.merge("status" => "checked", "publishing" => true, "queued_at" => 16.minutes.ago.iso8601))
    get "/design/themes/#{@theme.id}"
    assert_select "[data-controller~='design--reload']", count: 0
    assert_select "form[action$='/publication'] button"
  end

  test "while a publish runs the page reloads and offers Check, not Publish; Check replaces the publish" do
    check!
    @theme.update_columns(check_result: @theme.check_result.merge("publishing" => true, "queued_at" => Time.current.iso8601))
    get "/design/themes/#{@theme.id}"
    assert_select "[data-controller~='design--reload']"
    assert_select "form[action$='/check'] button", text: I18n.t("design.publishing.run_check")
    assert_select "form[action$='/publication']", count: 0

    post "/design/themes/#{@theme.id}/check"
    result = @theme.reload.check_result
    assert_equal "queued", result["status"]
    refute result["publishing"]
    assert result["queued_at"]
  end

  test "Publish is refused while a publish is under way" do
    check!
    post "/design/themes/#{@theme.id}/publication"
    assert @theme.reload.check_result["publishing"]
    assert @theme.check_result["queued_at"]
    assert_no_enqueued_jobs(only: Design::ThemePublishJob) { post "/design/themes/#{@theme.id}/publication" }
    assert_redirected_to "/design/themes/#{@theme.id}"
    assert_equal I18n.t("design.publishing.publish_in_flight"), flash[:alert]
  end

  test "a publish that fails says so and offers Check again" do
    check!
    post "/design/themes/#{@theme.id}/publication"
    @theme.base_paragraph_styles.find_by(name: "body").update!(font_size: 11.5) # changed before the job runs
    perform_enqueued_jobs
    result = @theme.reload.check_result
    assert_equal false, result["publishing"]
    assert_equal I18n.t("design.publishing.refusal.changed"), result["publish_error"]
    refute @theme.published?
    get "/design/themes/#{@theme.id}"
    assert_select "p", text: /#{I18n.t("design.publishing.publish_failed")}/
    assert_select "[data-controller~='design--reload']", count: 0
    assert_select "form[action$='/check'] button", text: I18n.t("design.publishing.run_check")
  end

  test "a published design is not published again" do
    published!
    post "/design/themes/#{@theme.id}/publication"
    assert_response :forbidden
  end

  test "a theme made invalid elsewhere can still be checked" do
    other = Design::Theme.create!(name: "#{@theme.name} 2", locale: @theme.locale, user_id: @theme.user_id, book_id: @theme.book_id)
    @theme.update_columns(name: other.name, book_types: %w[picture_book]) # a name clash and a misfit, written around validations
    refute @theme.reload.valid?
    post "/design/themes/#{@theme.id}/check"
    assert_redirected_to "/design/themes/#{@theme.id}"
    perform_enqueued_jobs
    assert_equal "checked", @theme.reload.check_result["status"]
    assert_includes @theme.check_result["errors"], I18n.t("design.publishing.book_types_misfit", types: "picture_book", size: @theme.size_key)
    refute Design::ThemePublisher.new(@theme).publishable?
  end

  test "a job that ends after the design was published leaves it alone" do
    published!
    @theme.update_columns(check_result: { "status" => "checked", "publishing" => true })
    Design::ThemePublishJob.perform_now(@theme)
    Design::ThemeCheckJob.perform_now(@theme)
    assert_equal({ "status" => "checked", "publishing" => true }, @theme.reload.check_result)
  end

  # Like ThemeCheckJob's writes: under the row lock, on the row as it is then (a race can't be
  # staged here, so the test records where the write happens).
  test "a failed publish's error is written under the theme's lock" do
    @theme.update_columns(check_result: { "publishing" => true, "queued_at" => Time.current.iso8601 })
    locked = false
    writes = []
    @theme.define_singleton_method(:with_lock) { |*args, &block| locked = true; super(*args, &block).tap { locked = false } }
    @theme.define_singleton_method(:update_columns) { |*args, **kw| writes << locked; super(*args, **kw) }
    Design::ThemePublishJob.perform_now(@theme)
    assert_equal [ true ], writes
    result = @theme.reload.check_result
    assert_equal [ false, I18n.t("design.publishing.refusal.not_checked") ], result.values_at("publishing", "publish_error")
  end

  def publish_with_stand_in!
    @theme.update!(check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(@theme) })
    writer = ->(theme, dir, _design, _published_at) { File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip bytes") } }
    Design::ThemePublisher.new(@theme, writer: writer).publish!
  end

  test "a published design downloads as its file; a draft has none" do
    get "/design/themes/#{@theme.id}/package"
    assert_response :not_found

    publish_with_stand_in!
    get "/design/themes/#{@theme.id}/package"
    assert_response :success
    assert_equal "zip bytes", response.body
    assert_match(/#{@theme.file_basename}\.book_design/, response.headers["Content-Disposition"])
  end

  test "a published design is copied to a new draft; the published one stays" do
    publish_with_stand_in!
    assert_difference -> { Design::Theme.count } do
      post "/design/themes/#{@theme.id}/draft_copy"
    end
    copy = Design::Theme.order(:id).last
    assert_redirected_to "/design/themes/#{copy.id}"
    assert copy.draft?
    assert_nil copy.check_result
    assert @theme.reload.published?
  end

  test "only a published design is copied to a new draft" do
    assert_no_difference -> { Design::Theme.count } do
      post "/design/themes/#{@theme.id}/draft_copy"
    end
    assert_response :not_found
  end

  test "a draft copy on a host that doesn't author system designs is the designer's" do
    Design.config.authoring = false
    publish_with_stand_in!
    assert @theme.reload.system?
    post "/design/themes/#{@theme.id}/draft_copy"
    copy = Design::Theme.order(:id).last
    assert_redirected_to "/design/themes/#{copy.id}"
    assert_equal users(:david).id, copy.user_id
  end

  test "a published design's page offers Copy to new draft, not the header's clone" do
    Design.config.authoring = false
    get "/design/themes/#{@theme.id}"
    assert_select "form[action$='/clone']", 1, "a read-only system draft is cloned from the header"

    publish_with_stand_in!
    get "/design/themes/#{@theme.id}"
    assert_select "form[action$='/clone']", count: 0
    assert_select "form[action$='/draft_copy'] button", text: I18n.t("design.publishing.copy_to_draft")
  end

  test "a published design's page is read-only: no editor links" do
    publish_with_stand_in!
    get "/design/themes/#{@theme.id}"
    assert_response :success
    assert_select "a[href*='/edit']", count: 0
    assert_select "[data-publishing=published]"
  end

  test "the theme form sets the book types; a type that doesn't fit the page is refused" do
    get "/design/themes/#{@theme.id}/edit"
    assert_select "input[type=checkbox][name='theme[book_types][]'][value=novel][checked]"

    patch "/design/themes/#{@theme.id}", params: { theme: { name: @theme.name, book_types: [ "", "novel", "essay" ] } }
    assert_equal %w[novel essay], @theme.reload.book_types

    patch "/design/themes/#{@theme.id}", params: { theme: { name: @theme.name, book_types: [ "", "picture_book" ] } }
    assert_equal %w[novel essay], @theme.reload.book_types
    assert_match(/picture_book/, flash[:alert])

    patch "/design/themes/#{@theme.id}", params: { theme: { name: @theme.name, book_types: [ "" ] } } # every box cleared
    assert_equal [], @theme.reload.book_types
  end
end
