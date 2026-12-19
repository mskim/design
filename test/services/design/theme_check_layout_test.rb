require "test_helper"

# Check's layout: each materialized size's samples laid out by DesignCraft with preflight on.
class Design::ThemeCheckLayoutTest < ActiveSupport::TestCase
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")

  def designcraft_cli!
    require "designcraft_rb"
    DesignCraftRb::Client.find_cli
  rescue LoadError, DesignCraftRb::CliNotFound => e
    skip e.message
  end

  # A designcraft-cli that is gone: every call fails with `error`; closing the file breaks the pipe.
  class DeadClient
    def initialize(error) = @error = error

    def execute(command, **) = command == "file.close" ? raise(Errno::EPIPE) : raise(@error, "engine gone")

    def method_missing(*) = raise(@error, "engine gone")

    def respond_to_missing?(*) = true
  end

  def materializer(theme, size)
    design = Design::BookDesignFile::DesignWriter.new(theme).design
    resolved = DesignCraftRb::BookDesign::Resolver.new(design, size: size).call
    Design::BookDesignFile::Materializer.new(resolved, name: theme.name, locale: theme.locale)
  end

  def issue(severity, kind, message, page: nil) = DesignCraftRb::Preflight::Issue.new(severity:, kind:, message:, page:)

  test "a font the layout falls back from is a warning, whatever the engine's severity (spec §5.3)" do
    require "designcraft_rb"
    sorted = Design::ThemeCheck::Layout.new.send(:sorted, [
      issue("error", "missingFontStyle", "Missing font style: A Bold (using A W30)"),
      issue("error", "missingFont", "Missing font: B", page: 1),
      issue("error", "overset", "Text overset", page: 0),
      issue("warning", "emptyText", "Empty text frame")
    ])
    assert_equal({ "errors" => [ "Text overset (page 1)" ],
                   "warnings" => [ "Missing font style: A Bold (using A W30)", "Missing font: B (page 2)", "Empty text frame" ] }, sorted)
  end

  test "an engine that times out or exits stops the check; another engine error is the cell's" do
    require "designcraft_rb"
    theme = Design::ThemeImportService.new(LEGACY).import!
    m = materializer(theme, "152x225")
    chapter = m.document_designs.find { it.doc_type == "chapter" }
    layout = Design::ThemeCheck::Layout.new
    Dir.mktmpdir do |work|
      [ DesignCraftRb::Timeout, DesignCraftRb::ProcessExited ].each do |error|
        assert_raises(error) { layout.send(:lay_out, DeadClient.new(error), chapter, m.paper_size, work, nil) }
      end
      cell = layout.send(:lay_out, DeadClient.new(DesignCraftRb::Error), chapter, m.paper_size, work, nil)
      assert_equal({ "pages" => 0, "errors" => [ "engine gone" ], "warnings" => [] }, cell)
    end
  end

  # The fixture's copyright asks for smShinShinMyungjoP Bold; a font folder holding only its W30
  # (copied from the machine's) makes the layout fall back, whatever else the machine has.
  FAMILY_FILE = "smShinShinMyungjoP-30.ttf"

  test "a missing font style lays out with a warning, not an error" do
    designcraft_cli!
    source = File.join(DesignCraftRb.font_dir.to_s, FAMILY_FILE)
    skip "#{FAMILY_FILE} is not in the font folder (#{DesignCraftRb.font_dir.inspect})" unless File.file?(source)
    theme = Design::ThemeImportService.new(LEGACY).import!
    Dir.mktmpdir("fonts") do |fonts|
      FileUtils.cp(source, fonts)
      grid = Design::ThemeCheck::Layout.new.call({ "152x225" => materializer(theme, "152x225") }, font_dir: fonts)
      copyright = grid.dig("152x225", "copyright")
      assert_equal [], copyright["errors"]
      assert_includes copyright["warnings"], "Missing font style: smShinShinMyungjoP Bold (using smShinShinMyungjoP W30)"
    end
  end

  test "the fixture Classic lays out at its own size and A4" do
    designcraft_cli!
    theme = Design::ThemeImportService.new(LEGACY).import!
    design = Design::BookDesignFile::DesignWriter.new(theme).design
    bd = DesignCraftRb::BookDesign
    materializers = %w[152x225 210x297].to_h do |size|
      [ size, Design::BookDesignFile::Materializer.new(bd::Resolver.new(design, size: size).call, name: theme.name, locale: theme.locale) ]
    end

    grid = Design::ThemeCheck::Layout.new.call(materializers)
    assert_equal %w[152x225 210x297], grid.keys
    chapter = grid.dig("210x297", "chapter")
    assert_operator chapter["pages"], :>=, 1
    assert_kind_of Array, chapter["errors"]
    refute grid["152x225"].key?("front_wing"), "cover panels are not laid out by Check"
  end
end
