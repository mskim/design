module Design
  # The preview unit's pictures (spec 2026-12-21 §6 "Previews", §7), passed as book_write passes
  # them: a heading image as the unit's heading_background (when the heading is an image, at
  # image_opacity), a full-page picture as its page_background (pages, fit, page_bg_opacity; never
  # on a cover piece). A picture whose file is gone, or that is none of the four formats, is left
  # out: Check reports it. A materialized design's pictures come from the image source
  # (Materializer::Built#picture_path). PreviewService includes this.
  module PreviewPictures
    private

    # The documents row's picture columns (UnitRows#update_document).
    def picture_columns = { heading_background: heading_picture, page_background: page_picture }.compact

    def heading_picture
      dd = document_design
      return unless dd.heading_bg_type == "image"

      path = dd.picture_path("heading_bg_image") or return
      { "type" => "image", "path" => path, "opacity" => (dd.image_opacity || 100) / 100.0 }
    end

    def page_picture
      dd = document_design
      return if Design::DocumentDesign::PAGE_BACKGROUND_EXCLUDED.include?(dd.doc_type)

      path = dd.picture_path("page_bg_image") or return
      settings = dd.page_background_settings
      { "path" => path, "pages" => settings[:pages], "fit" => settings[:fit], "opacity" => settings[:opacity] / 100.0 }
    end

    # A saved design's pictures, by blob, for its cache key: a new picture is a new preview.
    def picture_cache_parts
      Design::BookDesignFile::Pictures::KEYS.filter_map do |key|
        picture = document_design.public_send(key)
        picture.blob.key if picture.attached?
      end
    end
  end
end
