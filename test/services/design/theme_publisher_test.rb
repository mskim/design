require "test_helper"
require "designcraft_rb"

# Spec 2026-12-19 §6 "Publish" and §10 "Publish": only after a clean check of the draft as it is
# now; the file is written, the design_sha256 stamped, the draft locked.
class Design::ThemePublisherTest < ActiveSupport::TestCase
  include TestPictures

  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  # Stands in for Exporter#publish! (which needs designcraft-cli): a file in the given folder.
  WRITER = ->(theme, dir, _design, _published_at) { File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip") } }

  setup do
    Design.config.published_dir = Dir.mktmpdir("published") # first: test_helper restores Design.config
    @theme = Design::ThemeImportService.new(LEGACY).import!
    @theme.update!(book_types: %w[novel])
  end

  teardown { FileUtils.rm_rf(Design.published_dir) }

  def clean_check! = @theme.update!(check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(@theme) })

  def publisher(writer = WRITER) = Design::ThemePublisher.new(@theme, writer: writer)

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

  test "a design with pictures is published" do
    attach_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image, png_bytes(8, 6))
    clean_check!
    publisher.publish!
    assert @theme.reload.published?
  end

  test "a draft that got an unreadable picture after its clean check is refused as changed, and stays a draft" do
    clean_check!
    attach_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image, "not a picture".b)
    error = assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }
    assert_equal I18n.t("design.publishing.refusal.changed"), error.message
    refute @theme.reload.published?
    refute File.exist?(@theme.published_path)
  end

  # The real Exporter, but nothing is laid out: the pictures are resolved first, so no designcraft-cli.
  test "a picture whose file went missing after the check never publishes, and the job records why, localized" do
    missing_picture!(@theme.document_designs.find_by!(doc_type: "chapter"), :page_bg_image)
    clean_check! # the draft still hashes: the reference is cached, its file is not read
    client_open = DesignCraftRb::Client.method(:open)
    DesignCraftRb::Client.define_singleton_method(:open) { |*| raise "laid out before the pictures were resolved" }
    assert_nothing_raised { Design::ThemePublishJob.perform_now(@theme) }
    @theme.reload
    refute @theme.published?
    refute File.exist?(@theme.published_path)
    image = I18n.t("design.publishing.check.images.page_bg_image")
    assert_equal I18n.t("design.publishing.check.image_missing", doc_type: "chapter", image: image), @theme.check_result["publish_error"]
  ensure
    DesignCraftRb::Client.define_singleton_method(:open, client_open)
  end

  test "a picture the writer can't give a file for refuses the publish, localized" do
    clean_check!
    broken = Design::BookDesignFile::Pictures::Broken.new("images/x.png: its bytes lie", ref: "images/x.png", reason: "unreadable",
                                                          owners: [ [ "chapter", "heading_bg_image" ] ])
    error = assert_raises(Design::ThemePublisher::NotPublishable) { publisher(->(*) { raise broken }).publish! }
    image = I18n.t("design.publishing.check.images.heading_bg_image")
    assert_equal I18n.t("design.publishing.check.image_unreadable", doc_type: "chapter", image: image), error.message
    refute @theme.reload.published?
  end

  test "a published file is never replaced" do
    clean_check!
    FileUtils.mkdir_p(Design.published_dir)
    File.write(@theme.published_path, "older")
    error = assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! }
    assert_equal I18n.t("design.publishing.refusal.file_exists"), error.message, "no design holds the name: the generic refusal"
    assert_equal "older", File.read(@theme.published_path)
  end

  test "a name another published design holds is refused, naming that design and its owner" do
    clean_check!
    publisher.publish!
    other = Design::ThemeCloneService.new(@theme, user: users(:david)).clone
    other.update_columns(name: @theme.name) # the same file name, another owner
    other.update!(book_types: %w[novel], check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(other) })
    assert_equal @theme.file_basename, other.file_basename

    error = assert_raises(Design::ThemePublisher::NotPublishable) { Design::ThemePublisher.new(other, writer: WRITER).publish! }
    owner = I18n.t("design.publishing.refusal.system_owner")
    assert_equal I18n.t("design.publishing.refusal.file_taken", name: @theme.name, owner: owner), error.message
    assert_includes error.message, "«#{@theme.name}» (#{owner})"

    @theme.update_columns(user_id: users(:david).id)
    other.update_columns(user_id: nil)
    assert_includes Design::ThemePublisher.new(other.reload).refusal, "(#{users(:david).name})"
  end

  test "the manifest's published_at is the theme's" do
    clean_check!
    given = nil
    publisher(->(theme, dir, design, published_at) { given = published_at; WRITER.call(theme, dir, design, published_at) }).publish!
    assert_equal given, @theme.reload.published_at
  end

  # D2: the published file, its design_sha256 and the rows agree. A change made (and checked)
  # while the file was being laid out leaves the old file unpublished.
  test "a change made while the file is written is refused" do
    clean_check!
    meanwhile = lambda do |theme, dir, design, published_at|
      Design::Theme.find(theme.id).base_paragraph_styles.find_by(name: "body").update!(font_size: 11.5)
      Design::Theme.find(theme.id).update!(check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(Design::Theme.find(theme.id)) })
      WRITER.call(theme, dir, design, published_at)
    end
    error = assert_raises(Design::ThemePublisher::NotPublishable) { publisher(meanwhile).publish! }
    assert_equal I18n.t("design.publishing.refusal.changed"), error.message
    refute File.exist?(@theme.published_path)
    refute @theme.reload.published?
  end

  test "a change made while the file is written, without a new check, is refused" do
    clean_check!
    meanwhile = lambda do |theme, dir, design, published_at|
      Design::Theme.find(theme.id).base_paragraph_styles.find_by(name: "body").update!(font_size: 11.5)
      WRITER.call(theme, dir, design, published_at)
    end
    assert_raises(Design::ThemePublisher::NotPublishable) { publisher(meanwhile).publish! }
    refute File.exist?(@theme.published_path)
    refute @theme.reload.published?
  end

  test "a stamp that fails leaves no published file, and no work folder behind" do
    clean_check!
    def @theme.update!(*) = raise(ActiveRecord::RecordNotSaved, "stamp failed")
    assert_raises(ActiveRecord::RecordNotSaved) { publisher.publish! }
    refute File.exist?(@theme.published_path)
    refute Design::Theme.find(@theme.id).published?
    assert_empty Dir.children(Design.published_dir)
  end

  # A commit that fails after the link (the stamp rolled back) must not leave the file published.
  # Stand-in: the lock's transaction raises once its block (stamp and link) has run.
  test "a commit that fails after the link leaves no published file" do
    clean_check!
    def @theme.with_lock(*)
      super { yield; raise ActiveRecord::StatementInvalid, "commit failed" }
    end
    assert_raises(ActiveRecord::StatementInvalid) { publisher.publish! }
    refute Design::Theme.find(@theme.id).published?
    refute File.exist?(@theme.published_path)
    assert_empty Dir.children(Design.published_dir)
  end

  # File.link stubbed for one block; restored however it ends.
  def with_link_raising(error)
    File.singleton_class.alias_method(:__test_link, :link)
    File.singleton_class.define_method(:link) { |*| raise error }
    yield
  ensure
    File.singleton_class.alias_method(:link, :__test_link)
    File.singleton_class.remove_method(:__test_link)
  end

  test "a folder that can't hold a hard link refuses the publish, and rolls the stamp back" do
    clean_check!
    error = with_link_raising(Errno::ENOTSUP) { assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! } }
    assert_match(/#{Regexp.escape(I18n.t("design.publishing.refusal.cannot_link", error: ""))}/, error.message)
    refute Design::Theme.find(@theme.id).published?
    refute File.exist?(@theme.published_path)
  end

  test "a file of the name that appears just before the link is the name refusal" do
    clean_check!
    error = with_link_raising(Errno::EEXIST) { assert_raises(Design::ThemePublisher::NotPublishable) { publisher.publish! } }
    assert_equal I18n.t("design.publishing.refusal.file_exists"), error.message
    refute Design::Theme.find(@theme.id).published?
  end
end
