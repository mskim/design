require "designcraft_rb"

module Design
  # Writes one size's part of a theme's size_overrides (spec 2026-12-19 §4.2: an override per
  # size key, each part merged into its own level by the Resolver; §6: the studio's edits at a
  # derived size). A value is cast to what design.yml carries (style fields by their
  # ParagraphStyle column, margins as Float mm, the line count as Integer); nil or blank clears
  # the key, and mappings left empty go (a template theme keeps its size's key, as {}: it offers
  # the size only by naming it). Each write is validated as the whole design
  # (DesignWriter → DesignFile → Resolver at the size) and stored with update_column: the
  # default size's rows don't change, so theme.updated_at (part of every default-size preview's
  # cache key) stays, and no callback re-exports anything.
  #
  #   overrides = Design::SizeOverrides.new(theme, "210x297")
  #   overrides.set_style!("chapter", "title", "font_size" => "40")
  #   overrides.clear_style!("chapter", "title", %w[font_size])
  #   overrides.set_page!("top_margin_mm" => "20", "body_line_count" => "38")
  class SizeOverrides
    BD = DesignCraftRb::BookDesign

    # The design file's problems with the write (nothing was stored).
    class Invalid < StandardError
      attr_reader :problems

      def initialize(problems)
        @problems = Array(problems)
        super(@problems.join("; "))
      end
    end

    # The Page section's margin columns → design.yml's page.margins sides.
    MARGIN_SIDES = BookDesignFile::DesignWriter::MARGINS.invert.freeze
    PAGE_FIELDS = (MARGIN_SIDES.keys + %w[body_line_count]).freeze

    attr_reader :key

    def initialize(theme, key)
      @theme = theme
      @key = BD::HouseRules.size_key(*BD::HouseRules.dimensions(key))
      # The resolver applies size_overrides[default] at the default size too, bypassing the rows.
      raise ArgumentError, "#{@key} is the default size; edit its rows" if @key == theme.size_key
    end

    # { field => value } on doc_type's style `name`; a nil or blank value clears that field.
    # A legacy `forward` is written as the design file names it, `foreword`.
    def set_style!(doc_type, name, values)
      values = values.to_h { |field, value| [ field.to_s, style_value(field.to_s, value) ] }
      write do |override|
        row = dig!(override, "doc_types", Design::SizedView.doc_type(doc_type), "styles", name)
        values.each { |field, value| put(row, field, value) }
      end
    end

    def clear_style!(doc_type, name, fields) = set_style!(doc_type, name, fields.index_with(nil))

    # { column => value } for PAGE_FIELDS; a nil or blank value clears it.
    def set_page!(values)
      values = values.to_h { |field, value| [ page_field(field.to_s), page_value(field.to_s, value) ] }
      write do |override|
        values.each do |field, value|
          field == "body_line_count" ? put(dig!(override, "page"), field, value) : put(dig!(override, "page", "margins"), MARGIN_SIDES[field], value)
        end
      end
    end

    def clear_page!(fields) = set_page!(fields.index_with(nil))

    private

    # Read, change and store under the theme's row lock (with_lock reloads the theme first), so
    # two saves at once can't drop each other's key. lock! reloads the theme (drops cached
    # associations, raises if the passed theme has unsaved changes); under SQLite it is a
    # database-wide write lock.
    def write
      @theme.with_lock do
        raise Invalid, [ I18n.t("design.publishing.final") ] if @theme.published?

        all = (@theme.size_overrides || {}).deep_dup
        override = all[@key] || {}
        yield override
        prune!(override)
        if override.empty? && @theme.kind != "template"
          all.delete(@key)
        else
          all[@key] = override
        end
        validate!(all)
        @theme.update_column(:size_overrides, all)
        all
      end
    end

    def dig!(hash, *path) = path.reduce(hash) { |level, k| level[k] ||= {} }

    def put(hash, field, value)
      if value.nil?
        hash.delete(field)
      else
        hash[field] = value
      end
    end

    # Mappings a clear left empty go, bottom up.
    def prune!(hash)
      hash.each_value { prune!(it) if it.is_a?(Hash) }
      hash.delete_if { |_, v| v.is_a?(Hash) && v.empty? }
    end

    def style_value(field, value)
      raise ArgumentError, "not a style field: #{field}" unless Design::ParagraphStyle::STYLE_FIELDS.include?(field)
      return Design::ParagraphStyle.normalize_dropcap(value) if field == "dropcap"

      value = value.strip if value.is_a?(String)
      return nil if value.nil? || value == ""

      type = Design::ParagraphStyle.type_for_attribute(field)
      if type.type == :decimal && !value.is_a?(Numeric) && !value.to_s.match?(Design::ParagraphStyle::DECIMAL)
        raise Invalid, [ "#{field}: #{value.to_s.inspect} is not a number" ]
      end

      cast = type.cast(value)
      cast.is_a?(BigDecimal) ? cast.to_f : cast
    end

    def page_field(field)
      raise ArgumentError, "not a page field: #{field}" unless PAGE_FIELDS.include?(field)

      field
    end

    def page_value(field, value)
      text = value.to_s.strip
      return nil if value.nil? || text.empty?

      field == "body_line_count" ? Integer(text, 10) : Float(text)
    rescue ArgumentError
      raise Invalid, [ "#{field}: #{text.inspect} is not a #{field == 'body_line_count' ? 'whole number' : 'number'}" ]
    end

    def validate!(all)
      data = BookDesignFile::DesignWriter.new(@theme).to_h
      if all.empty?
        data.delete("size_overrides")
      else
        data["size_overrides"] = all
      end
      BD::Resolver.new(BD::DesignFile.new(data), size: @key).call
    rescue BD::DesignFile::Invalid => e
      raise Invalid, e.problems
    rescue BD::Error, BookDesignFile::DesignWriter::NoPaperSize => e
      raise Invalid, [ e.message ]
    end
  end
end
