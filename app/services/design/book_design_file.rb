module Design
  # Book designs as files (spec 2026-10-29) and the Design::Theme the studio edits. The file
  # format — the zip, its manifest, the name and language from the file name, the checks, the old
  # SQLite files told apart — is designcraft_rb's DesignCraftRb::BookDesign (Package, Name).
  # Here: a package read into a single-size theme (Loader) and a theme's size written as one
  # (Exporter), and a design file's rows filled onto an existing theme (fill!: a book's
  # working copy).
  #
  #   theme = Design::BookDesignFile.import("클래식.book_design")       # either format
  #   Design::BookDesignFile.export(theme, to: dir)                      # => ".../클래식.book_design"
  module BookDesignFile
    class Error < StandardError; end
    # create_only: a system theme of the name (and locale) is there already.
    class NameTaken < Error; end

    module_function

    # The file (a .book_design of either format) as a Design::Theme: Loader for a package, the
    # old SQLite files (Package::Legacy) through ThemeImportService. options go to Loader
    # (name:, locale:, font_dir:). create_only: true raises NameTaken where a system theme
    # matches the name, instead of updating it (a package only; an old SQLite file always
    # updates).
    def import(path, create_only: false, **options)
      require "designcraft_rb"
      DesignCraftRb::BookDesign::Package.open(path) { Loader.new(it, create_only: create_only, **options).load! }
    rescue DesignCraftRb::BookDesign::Package::Legacy
      # Its PublishedTheme is an Error too: one error for a published design, whichever the format.
      Design::ThemeImportService.new(path.to_s).import!
    end

    # A theme's size (default its first) written to the folder `to`; the file's path.
    def export(theme, to:, **options) = Exporter.new(theme, **options).export!(to)

    # Replaces `theme`'s rows (its paper size and document designs, base and table styles, base
    # fonts and default table style) with `design`'s (a DesignCraftRb::BookDesign::DesignFile)
    # at the design's default size, layered as written: nothing seeded, compacted or exported
    # (the caller exports). book_write fills a book's working copy with the design its published
    # file resolves to at the book's size (Resolved#design). The theme keeps its name, locale,
    # owner, book and state; its kind is the design's, and it has no size_overrides (a size's
    # design has none). A theme field (DesignWriter::THEME_FIELDS) the design leaves out is the
    # column's default. A published theme is refused; a failed fill changes nothing, the theme
    # object included. images: the design's image source (ref → a file's path) or {ref => bytes}:
    # each picture is attached as a blob of its own (spec 2026-12-21 §5); a design that names a
    # picture with none raises Error. pictures: false writes the rows and attaches no picture,
    # reading none (images is ignored): book_write's baseline (spec 2026-12-21 2b §4.2) takes the
    # references from the resolved design instead.
    def fill!(theme, design, images: nil, pictures: true)
      raise Error, "#{theme.name} (#{theme.locale}) is published; a published design never changes" if theme.published?

      reader = DesignReader.new(design)
      attributes = reader.theme_attributes
      fields = theme_fields(attributes["theme"])
      Design::Theme.transaction do
        theme.paper_sizes.destroy_all
        theme.base_paragraph_styles.destroy_all
        theme.table_styles.destroy_all
        theme.update!(fields.merge("kind" => design.kind, "size_overrides" => {}))
        RowWriter.new(theme, attributes, page_size_mm: reader.page_size_mm, images: images, pictures: pictures).write!
      end
      theme.reload
    rescue ActiveRecord::RecordInvalid, ActiveRecord::NotNullViolation => e
      # A null or bad value a hand-edited file puts in a column: a refusal, not a 500.
      theme.reload
      raise Error, "design rows are not valid: #{e.message}"
    rescue StandardError
      theme.reload
      raise
    end

    # design.yml's `theme:` fields over the columns' defaults, for the columns the host has (a
    # host migrates a new field's column after the gem knows it); checked (check_theme_fields!).
    def theme_fields(fields)
      defaults = Design::Theme.column_defaults.slice(*Design::Theme.stored_fields(DesignWriter::THEME_FIELDS))
      check_theme_fields!(defaults.merge(fields.to_h.compact.slice(*defaults.keys)))
    end

    # A file's theme fields, or Error where its default table style is none of the table styles:
    # an uploaded file's bad value is the import's one error, not a RecordInvalid.
    def check_theme_fields!(fields)
      style = fields["default_table_style"]
      return fields if style.nil? || Design::TableStyle::ALLOWED_NAMES.include?(style)

      raise Error, "default_table_style #{style.inspect} is not a table style (#{Design::TableStyle::ALLOWED_NAMES.join(', ')})"
    end

    # A size within SIZE_TOLERANCE_MM of a PaperSize::STANDARD_SIZES entry takes its names.
    SIZE_TOLERANCE_MM = 0.5

    # size_name ("152mmx225mm") and local_name, the name book_write finds a book's size by: a
    # standard size's ("신국판") within SIZE_TOLERANCE_MM, else its mm ("148.2x209.9").
    def size_names(width, height)
      standard = Design::PaperSize::STANDARD_SIZES.find do |s|
        (width - s[:width_mm]).abs <= SIZE_TOLERANCE_MM && (height - s[:height_mm]).abs <= SIZE_TOLERANCE_MM
      end
      w, h = (standard ? standard.values_at(:width_mm, :height_mm) : [ width, height ]).map { format("%g", it) }
      { size_name: "#{w}mmx#{h}mm", local_name: standard&.dig(:local_name) || "#{w}x#{h}" }
    end

    # [width, height] in mm (to 0.1) of a document.json's pages: a design's size.
    def page_size_mm(document)
      width, height = document.fetch("settings", {}).values_at("pageWidth", "pageHeight")
      raise Error, "the inner book has no page size" unless [ width, height ].all? { it.is_a?(Numeric) && it.positive? }

      [ width, height ].map { (it * 25.4 / 72).round(1) }
    end
  end
end
