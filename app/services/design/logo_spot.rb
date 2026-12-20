module Design
  # The book's logo spot on a design (spec 2026-12-21 §4.2): the front page and the spine (the
  # cover) and the inside cover hold the book's logo in a logo_width × logo_height box (mm; 20 when
  # unset), aligned and spaced by the page type's `logo` style. Without one it takes the publisher
  # style's alignment, with no space. designcraft_rb aligns left, center or right, so justify is
  # passed as left; space is never negative. The studio's previews draw the empty spot as the
  # engine's grey LOGO box; book_write places the logo itself (images plan C).
  #
  #   spot = Design::LogoSpot.for(document_design) # nil for any other page type
  #   spot.unit_logo                                # the inside cover unit's logo, in points
  #   spot.add_to_cover(rows)                       # the cover panel's logo block and style
  class LogoSpot
    DOC_TYPES = %w[front_page seneca inside_cover].freeze
    DEFAULT_MM = 20
    ALIGNS = %w[left center right].freeze

    def self.for(document_design) = (new(document_design) if DOC_TYPES.include?(document_design.doc_type))

    def initialize(document_design)
      @dd = document_design
      @styles = document_design.merged_paragraph_styles.index_by(&:name)
    end

    def width = points(@dd.logo_width)

    def height = points(@dd.logo_height)

    # left, center or right: the logo style's alignment, else the publisher's; justify is left.
    def align
      value = @styles["logo"]&.text_align.presence || @styles["publisher"]&.text_align.presence
      value = "left" if value == "justify"
      ALIGNS.include?(value) ? value : "center"
    end

    def space_before = space(:space_before)

    def space_after = space(:space_after)

    # The inside cover unit's `logo` (designcraft_rb UnitSpec): the placeholder box.
    def unit_logo
      { "placeholder" => true, "width" => width, "height" => height, "align" => align,
        "space_before" => space_before, "space_after" => space_after }
    end

    # The cover panel's logo block (the placeholder box) and its `logo` style, into `out` (a
    # DesignCraftRb::UnitRows): designcraft_rb's Cover stacks the front page's after the publisher
    # and stands the spine's at its foot.
    def add_to_cover(out)
      out.add_block(component: @dd.doc_type, sequence: 0, content: "", block_type: "logo",
                    metadata: { "placeholder" => true, "width" => width, "height" => height })
      out.delete_style("logo")
      out.add_style(name: "logo", display_name: "logo",
                    attributes: { "text_align" => align, "space_before" => space_before, "space_after" => space_after }.to_json)
    end

    private

    def points(mm) = (mm.to_f.positive? ? mm.to_f : DEFAULT_MM) * Design::PaperSize::MM2PT

    def space(field)
      value = @styles["logo"]&.public_send(field)
      [ value.to_f, 0.0 ].max
    end
  end
end
