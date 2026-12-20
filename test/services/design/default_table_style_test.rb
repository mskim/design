require "test_helper"
require "sqlite3"
require "designcraft_rb"

# Stage 2a Task 9b: a design's default table style (Design::Theme#default_table_style, "zebra"
# unless the designer picks another of Design::TableStyle::ALLOWED_NAMES) travels with its base
# fonts: design.yml's `theme:`, fill!, the Loader, the v5 manifest, the .db, a clone, a
# materialized design and a curated file.
class Design::DefaultTableStyleTest < ActiveSupport::TestCase
  BD = DesignCraftRb::BookDesign
  LEGACY = Rails.root.join("test/fixtures/files/sample.book_design")
  CURATED = Rails.root.join("test/fixtures/files/curated-classic-ko.db").to_s

  def source = @source ||= Design::ThemeImportService.new(LEGACY).import!

  def blank_theme = Design::Theme.create!(name: "DTS #{SecureRandom.hex(3)}", locale: "ko")

  def design_of(theme) = Design::BookDesignFile::DesignWriter.new(theme).design

  test "a theme's default table style is zebra, and only a table style's name" do
    theme = blank_theme
    assert_equal "zebra", theme.default_table_style
    Design::TableStyle::ALLOWED_NAMES.each { assert theme.update(default_table_style: it), it }
    assert_not theme.update(default_table_style: "plaid")
    assert theme.errors.of_kind?(:default_table_style, :inclusion)
  end

  test "design.yml carries it under theme, and fill! writes it back" do
    source.update!(default_table_style: "grid")
    assert_equal "grid", design_of(source).theme["default_table_style"]
    target = blank_theme
    Design::BookDesignFile.fill!(target, design_of(source))
    assert_equal "grid", target.default_table_style
    assert_equal "grid", design_of(target).theme["default_table_style"]
  end

  test "a design.yml without it fills the column default" do
    data = design_of(source).data
    data["theme"] = data["theme"].except("default_table_style")
    target = blank_theme
    target.update!(default_table_style: "minimal")
    Design::BookDesignFile.fill!(target, BD::DesignFile.new(data))
    assert_equal "zebra", target.default_table_style
  end

  test "a resolved design materializes with it" do
    source.update!(default_table_style: "striped")
    resolved = BD::Resolver.new(design_of(source), size: "152x225").call
    theme = Design::BookDesignFile::Materializer.new(resolved, name: "M", locale: "ko").theme
    assert_equal "striped", theme.default_table_style
  end

  test "the v5 manifest's rows carry it" do
    source.update!(default_table_style: "simple")
    assert_equal "simple", Design::BookDesignFile::Exporter.new(source).theme_attributes.dig("theme", "default_table_style")
  end

  test "the theme's .db carries it" do
    theme = blank_theme
    theme.update!(default_table_style: "minimal")
    path = Design::ThemeDbExportService.new(theme).export!
    db = SQLite3::Database.new(path, results_as_hash: true)
    assert_equal "minimal", db.get_first_row("SELECT default_table_style FROM themes")["default_table_style"]
  ensure
    db&.close
    File.delete(path) if path && File.exist?(path)
  end

  test "a clone keeps it" do
    theme = blank_theme
    theme.update!(default_table_style: "grid")
    assert_equal "grid", Design::ThemeCloneService.new(theme, book_id: 42).clone.default_table_style
  end

  test "a curated file with it sets it; one without it keeps the theme's" do
    theme = Design::Theme.create!(name: "Classic", locale: "ko", default_table_style: "striped")
    theme.paper_sizes.create!(size_name: "152mmx225mm", local_name: "신국판", width_mm: 152, height_mm: 225)
    Design::CuratedThemeImport.new(CURATED, theme: theme).import!
    assert_equal "striped", theme.reload.default_table_style

    Dir.mktmpdir do |dir|
      copy = File.join(dir, "classic-ko.db")
      FileUtils.cp(CURATED, copy)
      SQLite3::Database.new(copy).then do |db|
        db.execute("ALTER TABLE themes ADD COLUMN default_table_style TEXT")
        db.execute("UPDATE themes SET default_table_style = 'grid'")
        db.close
      end
      Design::CuratedThemeImport.new(copy, theme: theme).import!
      assert_equal "grid", theme.reload.default_table_style
    end
  ensure
    File.delete(theme.db_path) if theme&.persisted? && File.exist?(theme.db_path)
  end
  test "fill! refuses a design with an unknown default table style, naming it, and leaves the theme as it was" do
    data = design_of(source).data
    data["theme"] = data["theme"].merge("default_table_style" => "Plaid")
    target = blank_theme
    target.update!(default_table_style: "grid")
    target.paper_sizes.create!(size_name: "A4", local_name: "A4", width_mm: 210, height_mm: 297)
    before = [ target.paper_sizes.count, target.base_paragraph_styles.count, target.table_styles.count ]
    error = assert_raises(Design::BookDesignFile::Error) { Design::BookDesignFile.fill!(target, BD::DesignFile.new(data)) }
    assert_includes error.message, "Plaid"
    Design::TableStyle::ALLOWED_NAMES.each { assert_includes error.message, it }
    assert_equal before, [ target.paper_sizes.count, target.base_paragraph_styles.count, target.table_styles.count ]
    assert_equal "grid", target.reload.default_table_style
  end

  test "a published design's default table style fills a book's copy" do
    Design.config.published_dir = Dir.mktmpdir("published") # test_helper restores Design.config
    source.update!(book_types: %w[novel], default_table_style: "grid")
    source.update!(check_result: { "status" => "checked", "errors" => [], "design_sha256" => Design::ThemeCheck.design_sha256(source) })
    yaml = nil
    writer = lambda do |theme, dir, design, _published_at|
      yaml = design.to_yaml
      File.join(dir, "#{theme.file_basename}.book_design").tap { File.write(it, "zip") }
    end
    Design::ThemePublisher.new(source, writer: writer).publish!
    assert source.reload.published?

    target = blank_theme
    Design::BookDesignFile.fill!(target, BD::DesignFile.parse(yaml))
    assert_equal "grid", target.default_table_style
  ensure
    FileUtils.rm_rf(Design.published_dir)
  end

  test "a host without the column writes, fills and exports a design without it" do
    theme = blank_theme
    theme.paper_sizes.create!(size_name: "신국판", local_name: "신국판", width_mm: 152, height_mm: 225)
    column = Design::Theme.method(:default_table_style_column?)
    Design::Theme.define_singleton_method(:default_table_style_column?) { false }
    design = design_of(source)
    target = blank_theme
    Design::BookDesignFile.fill!(target, design)
    path = Design::ThemeDbExportService.new(target).export!
    db = SQLite3::Database.new(path, results_as_hash: true)
    assert_nil db.get_first_row("SELECT default_table_style FROM themes")["default_table_style"]
    assert Design::BookDesignFile::DesignWriter.new(theme).design
  ensure
    Design::Theme.define_singleton_method(:default_table_style_column?, column) if column
    db&.close
    File.delete(path) if path && File.exist?(path)
  end
end
