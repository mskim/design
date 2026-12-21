require "designcraft_rb"

module Design
  # A theme at one of its derived sizes (spec 2026-12-19 §6 "Sizes in the studio"). A derived
  # size has no rows: the draft's design.yml (ThemeCheck.written, rows plus size_overrides) is
  # resolved at the size and materialized as unsaved records, which the studio previews and the
  # inspector shows. One per request (everything is memoized); `reloaded` after a write.
  #
  #   sized = Design::SizedView.for(theme, params[:size])   # nil: the default size
  #   sized.document_design("chapter")                      # unsaved, resolved at the size
  #   sized.style_state("chapter", "title")                 # the style panel's state there
  #   sized.preview_service("chapter").generate
  class SizedView
    BD = DesignCraftRb::BookDesign

    # Not a size key, or a size the theme doesn't offer: a 404.
    class NotOffered < StandardError; end

    # The draft's design.yml can't be written or resolved (the message lists why).
    class Unavailable < StandardError; end

    # nil for no size or the default size's key (the default size, as before); else the view.
    # A row's doc type as the design file names it: book_write's legacy `forward` is `foreword`
    # (DesignFile normalizes it, and keeps `foreword` when a theme has both).
    def self.doc_type(doc_type) = BD::DesignFile::DOC_TYPE_ALIASES.fetch(doc_type.to_s, doc_type.to_s)

    def self.for(theme, key)
      key = key.to_s.strip
      return nil if key.empty?
      raise NotOffered, key unless key.match?(BD::HouseRules::SIZE_KEY)

      key = BD::HouseRules.size_key(*BD::HouseRules.dimensions(key))
      return nil if key == theme.size_key
      raise NotOffered, key unless theme.offered_size_keys.include?(key)

      new(theme, key)
    end

    attr_reader :theme, :key

    def initialize(theme, key)
      @theme = theme
      @key = key
    end

    # The same size read afresh (after a write to size_overrides).
    def reloaded = self.class.new(@theme, @key)

    def label = Design::PaperSize.key_label(@key)

    def default_label = Design::PaperSize.key_label(@theme.size_key)

    def design = written.first

    def sha = written.last

    # The design at this size: the default size scaled by the rules, then size_overrides[key].
    def resolved = @resolved ||= resolve(design)

    # doc_type's styles as this size's other layers give them (its own size_overrides[key] styles
    # left out; a chapter-level or theme-level override at the size stays, as the Resolver layers
    # theme, chapter, own): what a field shows when the size doesn't set it on doc_type, and what
    # an edit is compared with.
    def style_base(doc_type)
      doc_type = self.class.doc_type(doc_type)
      (@style_bases ||= {})[doc_type] ||= resolve do
        without { |o| o.dig("doc_types", doc_type)&.delete("styles") }
      end
    end

    # The size with only its own page section left out (the rules' margins and line count).
    def page_base = @page_base ||= resolve { without { |o| o.delete("page") } }

    # This size's override as stored ({} when none).
    def override = design.size_overrides[@key] || {}

    # The size's records, built here (not at first use) so a failure is Unavailable: a picture
    # whose file is gone, or whose bytes are not the ones its reference says, is first read when
    # the designs are built (BookDesignFile::Error from the image source). A picture that can't
    # be named stops `resolved` first (written's Unwritable); the image source's own Unwritable
    # is only a picture changed by another request between the two reads of the rows.
    def materializer
      @materializer ||= BookDesignFile::Materializer.new(resolved, name: @theme.name, locale: @theme.locale,
                                                         images: BookDesignFile::Pictures.of(@theme)).tap(&:document_designs)
    rescue BookDesignFile::Error, BD::Error, BookDesignFile::DesignWriter::Unwritable => e
      raise Unavailable, e.message
    end

    def paper_size = materializer.paper_size

    def document_design(doc_type) = materializer.document_design(self.class.doc_type(doc_type))

    # The style panel's state for `name` on `doc_type` at this size, shaped as
    # DocumentDesign#style_state: own is an unsaved row holding the fields this size sets (nil
    # when it sets none), parent_values the style by the rules alone, changed_fields the fields
    # this size sets. No user marks: push is the default size's.
    def style_state(doc_type, name)
      fields = style_override(doc_type, name)
      own = (Design::ParagraphStyle.new(styleable_type: "Design::DocumentDesign", name: name, **fields.symbolize_keys) if fields.any?)
      parent = base_style(doc_type, name)
      { own: own, parent_values: Design::ParagraphStyle::STYLE_FIELDS.index_with { parent[it] },
        changed_fields: Design::ParagraphStyle::STYLE_FIELDS & fields.keys, user_fields: [], has_parent: true }
    end

    # doc_type's style `name` as this size's other layers give it ({} when none): style_base's.
    def base_style(doc_type, name)
      doc_type = self.class.doc_type(doc_type)
      style_base(doc_type).styles(doc_type)[name] || {}
    end

    # The fields this size sets on doc_type's style `name` ({} when none).
    def style_override(doc_type, name)
      (override.dig("doc_types", self.class.doc_type(doc_type), "styles", name) || {}).slice(*Design::ParagraphStyle::STYLE_FIELDS)
    end

    # The style names this size sets anything on, for doc_type.
    def overridden_styles(doc_type) = (override.dig("doc_types", self.class.doc_type(doc_type), "styles") || {}).keys

    # A Page section column (*_margin_mm, body_line_count): what this size sets (nil when
    # nothing), and what the rules alone give.
    def page_override(column) = page_value(override["page"] || {}, column)

    def base_page(column) = page_value(page_base.page, column)

    def preview_service(doc_type, print_mode: false)
      doc_type = self.class.doc_type(doc_type)
      Design::PreviewService.new(document_design(doc_type), paper_size: paper_size, print_mode: print_mode,
                                 cache_dir: File.join("derived", @theme.id.to_s, @theme.locale.to_s, @key, doc_type, sha[0, 12]))
    end

    private

    def written
      @written ||= ThemeCheck.written(@theme)
    rescue BD::DesignFile::Invalid => e
      raise Unavailable, e.problems.join("; ")
    rescue BookDesignFile::DesignWriter::Unwritable => e
      raise Unavailable, e.message
    end

    def resolve(file = nil)
      BD::Resolver.new(file || yield, size: @key).call
    rescue BD::Error, BD::DesignFile::Invalid => e
      raise Unavailable, (e.respond_to?(:problems) ? e.problems.join("; ") : e.message)
    end

    # The draft's design file with size_overrides[key] changed by the block (the key stays, as {}
    # when it empties: a template design offers a size only by naming it).
    def without
      data = design.data.deep_dup
      overrides = (data["size_overrides"] ||= {})
      overrides[@key] = (overrides[@key] || {}).dup
      yield overrides[@key]
      BD::DesignFile.new(data)
    end

    def page_value(page, column)
      return page["body_line_count"] if column == "body_line_count"

      (page["margins"] || {})[SizeOverrides::MARGIN_SIDES.fetch(column)]
    end
  end
end
