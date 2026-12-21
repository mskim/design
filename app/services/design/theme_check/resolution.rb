require "designcraft_rb"

module Design
  class ThemeCheck
    # Spec 2026-12-21 §6: a JPEG or PNG that prints under 300 dpi is a warning, once per picture, at
    # the size it prints lowest at (across every size given, so a size that failed to materialize
    # never changes what the others measure). Boxes in points, as designcraft_rb places the pictures:
    # - a full-page fill covers the page and the bleed, cropped, so the larger ratio scales it.
    #   BLEED is counted past every edge, the most a page takes (a spread's page takes it on three):
    #   the warning is never late;
    # - a fit lies whole inside the page, so the smaller ratio scales it;
    # - a heading image covers its band: the page's width and the bleed, from the bleed above the
    #   page to the heading's foot (top margin + heading lines × line height), and only on a page
    #   type the engine draws the band for (HEADING_BAND).
    # SVG and PDF are exempt, and so is a picture whose size can't be read
    # (DesignCraftRb::ImageSize reads JPEG and PNG headers).
    class Resolution
      MIN_DPI = 300
      RASTER = %w[.jpg .png].freeze
      BLEED = DesignCraftRb::Figures::BLEED
      # The page types designcraft_rb draws a heading band for: Chapter#add_heading_background
      # draws it only for an instance_of?(Chapter), and DocProcessor.unit (designcraft_rb
      # lib/designcraft_rb/doc_processor.rb; its map is inline, not data) lays out as a Chapter the
      # page types its map doesn't name. Covers are DocProcessor::Cover's: no band. A page type
      # this doesn't name is never measured; add one here once the engine draws its band.
      HEADING_BAND = %w[chapter foreword prologue epilogue appendix help information].freeze

      # The warnings for `materializers` ({ size key => Materializer }): each picture under
      # MIN_DPI at its lowest, named with that size.
      def self.warnings(materializers)
        lowest = {}
        materializers.each do |size, materializer|
          new(materializer, size).measures.each do |doc_type, key, dpi|
            lowest[[ doc_type, key ]] = [ dpi, size ] if lowest[[ doc_type, key ]].nil? || dpi < lowest[[ doc_type, key ]].first
          end
        end
        lowest.filter_map { |(doc_type, key), (dpi, size)| warning(doc_type, key, dpi, size) if dpi < MIN_DPI }
      end

      def self.warning(doc_type, key, dpi, size)
        I18n.t("design.publishing.check.low_resolution", doc_type: doc_type, dpi: dpi, size: size,
                                                          image: I18n.t("design.publishing.check.images.#{key}"))
      end

      def initialize(materializer, size)
        @materializer = materializer
        @size = size
      end

      # [doc_type, key, dpi] for each picture measured at this size.
      def measures
        @materializer.document_designs.flat_map { boxes(it) }.filter_map do |dd, key, box, mode|
          path = dd.picture_path(key) or next
          dpi = dpi(path, box, mode) or next
          [ dd.doc_type, key, dpi ]
        end
      end

      private

      # [dd, key, [width, height], :cover | :inside] for each picture dd can show.
      def boxes(dd)
        ps = @materializer.paper_size
        width = ps.width_pt.to_f
        height = ps.height_pt.to_f
        found = []
        if dd.heading_bg_type == "image" && dd.heading_height_in_lines.to_i.positive? && HEADING_BAND.include?(dd.doc_type)
          foot = ps.top_margin_pt.to_f + (dd.heading_height_in_lines.to_i * dd.body_line_height.to_f)
          found << [ dd, "heading_bg_image", [ width + BLEED, foot + BLEED ], :cover ]
        end
        unless Design::DocumentDesign::PAGE_BACKGROUND_EXCLUDED.include?(dd.doc_type)
          if dd.page_background_settings[:fit] == "fit"
            found << [ dd, "page_bg_image", [ width, height ], :inside ]
          else
            found << [ dd, "page_bg_image", [ width + (2 * BLEED), height + (2 * BLEED) ], :cover ]
          end
        end
        found
      end

      # The dots per inch the picture prints at in `box`, floored; nil for SVG, PDF or an unknown size.
      def dpi(path, box, mode)
        return unless RASTER.include?(File.extname(path))

        pixels_wide, pixels_high = DesignCraftRb::ImageSize.dimensions(path)
        return unless pixels_wide.to_i.positive? && pixels_high.to_i.positive?

        ratios = [ box[0] / pixels_wide, box[1] / pixels_high ]
        (72 / (mode == :cover ? ratios.max : ratios.min)).floor
      end
    end
  end
end
