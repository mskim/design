require "designcraft_rb"

module Design
  class ThemeCheck
    # Spec 2026-12-21 §6: a JPEG or PNG that prints under 300 dpi at the largest size the design
    # offers is a warning. Boxes in points, as designcraft_rb places the pictures:
    # - a full-page fill covers the page and the bleed, cropped, so the larger ratio scales it.
    #   BLEED is counted past every edge, the most a page takes (a spread's page takes it on three):
    #   the warning is never late;
    # - a fit lies whole inside the page, so the smaller ratio scales it;
    # - a heading image covers its band: the page's width and the bleed, from the bleed above the
    #   page to the heading's foot (top margin + heading lines × line height).
    # SVG and PDF are exempt, and so is a picture whose size can't be read
    # (DesignCraftRb::ImageSize reads JPEG and PNG headers).
    class Resolution
      MIN_DPI = 300
      RASTER = %w[.jpg .png].freeze
      BLEED = DesignCraftRb::Figures::BLEED

      # The warnings at the largest size of `materializers` ({ size key => Materializer }).
      def self.warnings(materializers)
        size, materializer = materializers.max_by { |_, m| m.paper_size.width_mm.to_f * m.paper_size.height_mm.to_f }
        size ? new(materializer, size).warnings : []
      end

      def initialize(materializer, size)
        @materializer = materializer
        @size = size
      end

      def warnings
        @materializer.document_designs.flat_map { boxes(it) }.filter_map do |dd, key, box, mode|
          path = dd.picture_path(key) or next
          dpi = dpi(path, box, mode) or next
          warning(dd.doc_type, key, dpi) if dpi < MIN_DPI
        end
      end

      private

      # [dd, key, [width, height], :cover | :inside] for each picture dd can show.
      def boxes(dd)
        ps = @materializer.paper_size
        width = ps.width_pt.to_f
        height = ps.height_pt.to_f
        found = []
        if dd.heading_bg_type == "image" && dd.heading_height_in_lines.to_i.positive?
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

      def warning(doc_type, key, dpi)
        I18n.t("design.publishing.check.low_resolution", doc_type: doc_type, dpi: dpi, size: @size,
                                                          image: I18n.t("design.publishing.check.images.#{key}"))
      end
    end
  end
end
