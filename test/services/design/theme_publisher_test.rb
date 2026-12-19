require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §6 "Publish" and §10 "Publish": only after a clean check of the draft as it is
# now; the file is written, the design_sha256 stamped, the draft locked.
class Design::ThemePublisherTest < ActiveSupport::TestCase
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  # Stands in for Exporter#publish! (which needs designcraft-cli): a file in the given folder.
  WRITER = ->(theme, dir, _design) { File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip") } }

  setup do
    @theme = Design::ThemeImportService.new(LEGACY).import!
    @theme.update!(book_types: %w[novel])
    Design.config.published_dir = Dir.mktmpdir("published") # test_helper restores Design.config
  end

  teardown { FileUtils.rm_rf(Design.published_dir) }

  def clean_check! = @theme.update!(check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(@theme) })

  def publisher = Design::ThemePublisher.new(@theme, writer: WRITER)

  test "a draft with a clean, current check is published, stamped and locked" do
    clean_check!
    path = publisher.publish!
    assert_equal @theme.published_path, path
    assert File.exist?(path)
    @theme.reload
    assert @theme.published?
    assert @theme.published_at
    assert_equal @theme.check_result["design_sha256"], @theme.design_sha256
    refute @theme.editable_by?(users(:david))
  end

  test "publishing is refused without a check, after one with errors, and after a change" do
    assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }

    @theme.update!(check_result: { "status" => "checked", "errors" => [ "x" ], "design_sha256" => Design::ThemeCheck.design_sha256(@theme) })
    assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }

    clean_check!
    @theme.base_paragraph_styles.find_by(name: "body").update!(font_size: 11.5)
    error = assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }
    assert_equal I18n.t("design.publishing.refusal.changed"), error.message
    refute File.exist?(@theme.published_path)
  end

  test "a published file is never replaced" do
    clean_check!
    FileUtils.mkdir_p(Design.published_dir)
    File.write(@theme.published_path, "older")
    assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }
    assert_equal "older", File.read(@theme.published_path)
  end
end
