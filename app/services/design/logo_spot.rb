module Design
  # The book's logo spot on a design (spec 2026-12-21 §4.2): the front page and the spine (the
  # cover) and the inside cover hold the book's logo in a logo_width × logo_height box (mm; 20 when
  # unset), aligned and spaced by the page type's `logo` style. Without one it takes the publisher
  # style's alignment (the body's without that), with no space. designcraft_rb aligns left,
  # center or right, so justify is passed as left; space is never negative. The studio's previews
  # draw the empty spot as the engine's grey LOGO box; book_write gives the book's logo file as
  # path: (images plan C), in the same box, aligned and spaced alike.
  #
  #   spot = Design::LogoSpot.for(document_design) # nil for any other page type
  #   spot.unit_logo                                # the inside cover unit's logo, in points
  #   spot.unit_logo(path: "/…/logo.png")           # the same, the book's logo file
  #   spot.add_to_cover(rows)                       # the cover panel's logo block and style
  #   spot.add_to_cover(rows, path: "/…/logo.png")
  class LogoSpot
    DOC_TYPES = %w[front_page seneca inside_cover].freeze
    # The spots whose logo reads the `logo` style. The spine's stands centred at its foot, whatever
    # the style says (designcraft_rb Cover#spine_logo): the studio offers it only the box.
    STYLED_DOC_TYPES = (DOC_TYPES - %w[seneca]).freeze
    DEFAULT_MM = 20
    ALIGNS = %w[left center right].freeze
    ALIGN_STYLES = %w[logo publisher body].freeze

    def self.for(document_design) = (new(document_design) if DOC_TYPES.include?(document_design.doc_type))

    def initialize(document_design)
      @dd = document_design
      @styles = document_design.merged_paragraph_styles.index_by(&:name)
    end

    def width = points(@dd.logo_width)

    def height = points(@dd.logo_height)

    # left, center or right: the first of the logo, publisher and body styles' alignments that is
    # one (justify is left), else center. The body is the engine's inside cover's fallback for the
    # publisher (FrontPages#publisher_align); a value that is none of these falls through.
    def align
      ALIGN_STYLES.each do |name|
        value = @styles[name]&.text_align.to_s
        value = "left" if value == "justify"
        return value if ALIGNS.include?(value)
      end
      "center"
    end

    def space_before = space(:space_before)

    def space_after = space(:space_after)

    # The inside cover unit's `logo` (designcraft_rb docs/unit_spec.md "logo"): the file at `path`
    # fitted into the box, or without one the placeholder box.
    def unit_logo(path: nil)
      box(path).merge("align" => align, "space_before" => space_before, "space_after" => space_after)
    end

    # The cover panel's logo block (the file at `path`, or the placeholder box) and its `logo`
    # style, into `out` (a DesignCraftRb::UnitRows): designcraft_rb's Cover (Cover#logo_box) stacks
    # the front page's after the publisher and stands the spine's at its foot.
    def add_to_cover(out, path: nil)
      out.add_block(component: @dd.doc_type, sequence: 0, content: "", block_type: "logo", metadata: box(path))
      out.delete_style("logo")
      out.add_style(name: "logo", display_name: "logo",
                    attributes: { "text_align" => align, "space_before" => space_before, "space_after" => space_after }.to_json)
    end

    private

    # The engine's logo source and box: { path } or { placeholder: true }, with width and height.
    def box(path)
      source = path ? { "path" => path.to_s } : { "placeholder" => true }
      source.merge("width" => width, "height" => height)
    end

    def points(mm) = (mm.to_f.positive? ? mm.to_f : DEFAULT_MM) * Design::PaperSize::MM2PT

    def space(field)
      value = @styles["logo"]&.public_send(field)
      [ value.to_f, 0.0 ].max
    end
  end
end
