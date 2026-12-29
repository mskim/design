module Design
  module DocumentDesignEditing
    extend ActiveSupport::Concern

    include Design::DocumentDesignPreview

    # POST renders unsaved tabs-form edits (a live copy). At a derived size the tabs form is
    # read-only, so a POST there renders the size's saved state like a GET.
    def preview
      live = request.post? && @sized.nil?
      dd = live ? build_preview_design : @document_design
      result = preview_service(dd, live: live).generate
      component = preview_component(result, dd)

      if request.post?
        render turbo_stream: turbo_stream.replace("preview_frame", html: component.call.html_safe)
      else
        render component
      end
    end

    # print=1 comes from the studio frame's URLs (always print mode where the
    # binding applies); the theme page's cards and design_preview_img call this
    # without it and stay normal. size=<key>: the derived size's render.
    def preview_jpg
      return send_live_jpg if params[:live].present?

      print = params[:print] == "1"
      service = if @sized
        @sized.preview_service(@document_design.doc_type, print_mode: print)
      else
        Design::PreviewService.new(@document_design, paper_size: @paper_size, print_mode: print)
      end
      result = service.generate
      page = params.fetch(:page, 1).to_i
      path = preview_pages(result)[page - 1]&.dig(:jpg_path) if result[:success] && page >= 1
      if path && File.exist?(path)
        send_file path, type: "image/jpeg", disposition: "inline"
      else
        head :not_found
      end
    end

    def properties_panel
      render Design::Views::DocumentDesigns::PropertiesPanel.new(theme: @theme, paper_size: @paper_size, document_design: @document_design, editable: editable?, tab: params[:tab], sized: @sized)
    end

    # Old style links (panel?level=…&style_id=…, pre-D2b bookmarks and
    # preview pages): styles are keyed by name now. A row that is gone falls
    # back to the document view; an unknown level is a malformed link (404).
    def panel
      return head(:not_found) unless KNOWN_STYLE_LEVELS.include?(params[:level])
      style = find_panel_style(params[:level], params[:style_id])
      redirect_to helpers.theme_paper_size_document_design_style_path(
        @theme, @paper_size, @document_design, style.name, preview_mode: params[:preview_mode].presence, size: @sized&.key)
    rescue ActiveRecord::RecordNotFound
      fall_back_to_document_view
    end

    private

    KNOWN_STYLE_LEVELS = %w[theme paper document].freeze

    # A live-preview render's page, exactly as rendered (never re-rendered: the
    # saved design would come back instead of the unsaved edits).
    def send_live_jpg
      path = Design::PreviewService.live_jpg_path(@document_design.id, params[:live], params.fetch(:page, 1))
      return head(:not_found) unless path && File.exist?(path)
      send_file path, type: "image/jpeg", disposition: "inline"
    end

    def find_panel_style(level, id)
      case level
      when "theme"    then @theme.base_paragraph_styles.find(id)
      when "paper"    then @paper_size.paragraph_styles.find(id)
      when "document" then @document_design.paragraph_styles.find(id)
      else raise ActiveRecord::RecordNotFound
      end
    end

    def build_preview_design
      dd = @document_design.dup
      dd.id = @document_design.id
      permitted = document_design_params.except(*Design::BookDesignFile::Pictures::KEYS) # a live copy uploads nothing
      he_attrs = permitted.delete(:heading_elements_attributes)
      dd.assign_attributes(permitted)
      share_saved_pictures(dd)
      elements = if he_attrs.present?
        he_attrs.values.reject { |h| h["_destroy"] == "1" }.map do |attrs|
          Design::HeadingElement.new(attrs.except("id", "_destroy"))
        end
      else
        @document_design.heading_elements.map(&:dup)
      end
      # In-memory ONLY — NOT `dd.heading_elements = elements` (the collection setter destroys real rows via dependent: :destroy).
      dd.association(:heading_elements).target = elements
      dd
    end

    # Pictures, and how a page background shows, are the whole design's (spec 2026-12-21 §4.2): only
    # the default size's rows take them, the rows design.yml is written from. design.yml's own keys.
    PICTURE_PARAMS = Design::BookDesignFile::Pictures::Images::LAYOUT_KEYS
    PAGE_BACKGROUND_PARAMS = (PICTURE_PARAMS - Design::BookDesignFile::Pictures::KEYS).freeze

    def document_design_params
      permitted = params.require(:document_design).permit(
        :heading_height_in_lines, :heading_v_align,
        :toc_v_align, :toc_part_indent,
        :has_header, :has_footer,
        :header_left_content_string, :header_right_content_string,
        :footer_left_content_string, :footer_right_content_string,
        :header_left_y_offset, :header_right_y_offset,
        :footer_left_y_offset, :footer_right_y_offset,
        :show_header_footer_on_first_page,
        :heading_bg_type, :heading_bg_color,
        :heading_bg_gradient_start, :heading_bg_gradient_end, :heading_bg_gradient_angle,
        :text_box_anchor_position, :text_box_grid_width, :text_box_grid_height,
        :page_bg_color, :has_document_cover, :cover_type,
        :image_opacity, :logo_width, :logo_height,
        *PICTURE_PARAMS,
        heading_elements_attributes: [ :id, :element_type, :style_name, :position, :_destroy ]
      )
      permitted = permitted.except(*PICTURE_PARAMS) unless @paper_size.default_size?
      permitted = permitted.except(*PAGE_BACKGROUND_PARAMS) unless Design::DocumentDesign.page_background_columns?
      permitted = permitted.except(:toc_part_indent) unless Design::DocumentDesign.column_names.include?("toc_part_indent")
      permitted
    end

    # The pictures whose remove box is ticked, unless the same save brings a new one.
    def picture_removals
      return [] unless @paper_size.default_size?

      Design::BookDesignFile::Pictures::KEYS.select do |key|
        params.dig(:document_design, "remove_#{key}") == "1" && params.dig(:document_design, key).blank?
      end
    end

    # The live copy shows the saved pictures (a new upload shows once saved), less any whose remove
    # box is ticked. In memory only, like its heading elements.
    def share_saved_pictures(dd)
      removed = picture_removals
      Design::BookDesignFile::Pictures::KEYS.each do |key|
        saved = removed.include?(key) ? nil : @document_design.public_send(:"#{key}_attachment")
        dd.association(:"#{key}_attachment").target = saved
      end
    end

    # The tabs form's Save: the layout, the pictures whose remove box is ticked and the logo style,
    # all or none. The removed pictures' blobs (to purge once committed), or nil when the design is
    # invalid or the logo style can't be saved.
    def save_document_design
      removals = picture_removals
      @document_design.transaction do
        raise ActiveRecord::Rollback unless @document_design.update(document_design_params)

        removed = removals.map { detach_picture(it) }
        @document_design.touch if removed.any?
        save_logo_style
        removed
      end
    rescue ActiveRecord::RecordInvalid
      nil
    end

    # Takes the picture off and gives back its blob: purging it is for after the commit (a copy of
    # the theme may share it; ActiveStorage keeps a blob while any attachment uses it).
    def detach_picture(key)
      picture = @document_design.public_send(key)
      picture.blob.tap { picture.detach }
    end

    LOGO_STYLE_FIELDS = %w[text_align space_before space_after].freeze

    # The logo section's alignment and spacing: the page type's `logo` style (Design::LogoSpot),
    # on every size, a blank value back to inherit. Only where the page type's logo reads it.
    def save_logo_style
      return unless Design::LogoSpot::STYLED_DOC_TYPES.include?(@document_design.doc_type)
      return unless params[:logo_style].is_a?(ActionController::Parameters)

      values = params[:logo_style].permit(*LOGO_STYLE_FIELDS).to_h
      values["text_align"] = nil if values.key?("text_align") && !Design::LogoSpot::ALIGNS.include?(values["text_align"])
      return if values.values.all?(&:blank?) && !@document_design.paragraph_styles.exists?(name: "logo")

      @document_design.set_style_fields!("logo", values)
      # A Save that blanks every field leaves no `logo` row with nothing set (it has no parent).
      @document_design.drop_empty_style!("logo")
    end
  end
end
