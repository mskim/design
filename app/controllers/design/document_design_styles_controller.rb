module Design
  # A doc type's paragraph style, keyed by name (D2b). Writes go through
  # DocumentDesign's field-level operations — one field per request, or one
  # 🔗 group (`values[...]` / `fields[]`, D5) — which apply to this doc type
  # on every paper size — then re-export the theme .db and answer with turbo
  # streams: a morph of the panel's #style-panel-content and, unless
  # render_preview=0 (more saves are queued), the preview frame.
  #
  # At a derived size (size=<key>, Design::SizedRequest; spec 2026-12-19 §6) a field, group or
  # revert goes into theme.size_overrides[size] for this doc type instead (no rows, no export:
  # the theme .db holds the default size's rows); new, create, destroy and push are the
  # default size's (403).
  class DocumentDesignStylesController < Design::ApplicationController
    include Design::DocumentDesignPreview
    include Design::SizedRequest

    RESERVED_STYLE_NAMES = %w[new].freeze # styles/new is the form

    before_action :set_theme
    before_action :set_paper_size
    before_action :set_document_design
    before_action :set_size
    before_action :ensure_theme_editable
    before_action :default_size_only, only: [ :new, :create, :destroy, :push ]
    # `only:` lists, never `except: [:new, :create]` — raise_on_missing_callback_actions.
    before_action :ensure_style_exists, only: [ :show, :update_field, :revert_field, :destroy, :push ]
    before_action :ensure_style_field, only: [ :update_field, :revert_field ]

    # GET styles/:name — embedded in the design editor (a properties_panel
    # frame request) or the full-page editor (preview-overlay clicks).
    def show
      if turbo_frame_request?
        render embedded_panel
      else
        render Design::Views::ParagraphStyles::EditPage.new(
          theme: @theme, paper_size: @paper_size, document_design: @document_design, style_name: style_name,
          urls: style_urls(preview_mode: "single"), back_url: editor_url, editable: editable?, sized: @sized)
      end
    end

    # GET styles/new
    def new
      render new_style_form
    end

    # POST styles (name, korean_name). A name no layer defines becomes an empty
    # row on every size of this doc type; an existing one just opens.
    def create
      name = params[:name].to_s.strip
      korean = params[:korean_name].to_s.strip.presence
      if (error = new_style_error(name))
        return render turbo_stream: turbo_stream.replace("properties_panel", new_style_form(name: name, korean_name: korean, error: error)),
                      status: :unprocessable_entity
      end
      unless @document_design.style_exists?(name)
        @document_design.create_style!(name, korean_name: korean)
        Design::ThemeDbExportService.new(@theme).export!
      end
      @style_name = name
      render turbo_stream: turbo_stream.replace("properties_panel", embedded_panel)
    end

    # PATCH styles/:name/field (field, value). The value is validated on the
    # row it lands on for this size (existing or new); a failure writes nothing.
    # Only a string (or nothing) is a value: value[]= / value[a]= are a 400 —
    # except dropcap, whose value[lines]= … parts are one Hash, normalised here.
    def update_field
      return update_group if params.key?(:values)
      value = field_value
      return head(:bad_request) if value == :invalid
      row = target_row
      row[field] = value.is_a?(String) ? value.strip : value
      return render_invalid_field(row, value) unless style_row_valid?(row)

      return write_size_override(field => value) if @sized

      @document_design.set_style_field!(style_name, field, value)
      render_saved
    end

    # DELETE styles/:name/field (field): back to inherit on every size.
    def revert_field
      return revert_group if params.key?(:fields)
      return write_size_override(field => nil) if @sized

      @document_design.revert_style_field!(style_name, field)
      render_saved
    end

    # DELETE styles/:name: every field back to inherit on every size.
    def destroy
      @document_design.revert_style!(style_name)
      render_saved
    end

    # POST styles/:name/push: this doc type's user-changed fields to its
    # parent (theme for chapter, chapter for the rest).
    def push
      @document_design.push_style!(style_name)
      render_saved
    rescue Design::DocumentDesign::MissingChapterError => e
      message = I18n.t("design.style_panel.errors.missing_chapter", sizes: e.sizes.join(", "))
      render turbo_stream: panel_streams(error: message), status: :unprocessable_entity
    end

    private

    def set_paper_size
      @paper_size = @theme.paper_sizes.find(params[:paper_size_id])
    end

    def set_document_design
      @document_design = @paper_size.document_designs.find(params[:document_design_id])
    end

    def style_name = @style_name ||= params[:name].to_s
    def field = params[:field].to_s
    def render_preview? = params[:render_preview] != "0"

    def ensure_style_exists
      return if @document_design.style_exists?(style_name)
      action_name == "show" ? fall_back_to_document_view : head(:not_found)
    end

    def ensure_style_field
      group_key = action_name == "update_field" ? :values : :fields
      return if params.key?(group_key)
      head :bad_request unless Design::ParagraphStyle::STYLE_FIELDS.include?(field)
    end

    # The row an edit is validated on: this size's row (new when the doc type has none); at a
    # derived size always a fresh one — nothing is saved there, the values go to size_overrides.
    def target_row
      found = @document_design.paragraph_styles.find_by(name: style_name) unless @sized
      found || Design::ParagraphStyle.new(styleable: @document_design, name: style_name)
    end

    # The style panel's checks on the row. At a derived size the fresh row is never saved, so its
    # name clashing with the doc type's own row of that name ("has already been taken") isn't a
    # problem with the value.
    def style_row_valid?(row)
      return row.valid?(:style_panel) unless @sized

      row.validate(:style_panel)
      row.errors.delete(:name, :taken)
      row.errors.empty?
    end

    # The PATCH value: a String or nil; for dropcap a normalised Hash from
    # value[...] or a JSON string (nil when blank or not a hash, so it reverts
    # rather than storing an override of nothing); :invalid for any other non-String.
    def field_value
      value = params[:value]
      if field == "dropcap" && (value.is_a?(String) || value.is_a?(ActionController::Parameters))
        return Design::ParagraphStyle.normalize_dropcap(value)
      end
      value.nil? || value.is_a?(String) ? value : :invalid
    end

    def render_invalid_field(row, value)
      messages = row.errors[field].presence || row.errors.full_messages
      render turbo_stream: panel_streams(field_errors: { field => messages }, attempted: { field => value.is_a?(Hash) ? value.to_json : value.to_s }),
             status: :unprocessable_entity
    end

    # PATCH styles/:name/field with values[...] (D5): one 🔗 group — the four
    # sides' thicknesses, their colours, or the four corners — validated on the
    # row it lands on for this size and written together; a failure writes nothing.
    def update_group
      values = group_values or return head(:bad_request)
      row = target_row
      values.each { |f, v| row[f] = v.strip }
      return render_invalid_group(row, values) unless style_row_valid?(row)

      return write_size_override(values) if @sized

      @document_design.set_style_fields!(style_name, values)
      render_saved
    end

    # DELETE styles/:name/field with fields[]: the group back to inherit on every size.
    def revert_group
      fields = group_fields or return head(:bad_request)
      return write_size_override(fields.index_with(nil)) if @sized

      @document_design.revert_style_fields!(style_name, fields)
      render_saved
    end

    # values[...] naming exactly one link group, every value a String.
    def group_values
      set = params[:values]
      return nil unless set.is_a?(ActionController::Parameters)
      values = set.to_unsafe_h.to_h
      values if values.values.all?(String) && Design::ParagraphStyle.link_group_for(values.keys)
    end

    # fields[] naming exactly one link group.
    def group_fields
      fields = params[:fields]
      fields if fields.is_a?(Array) && fields.all?(String) && Design::ParagraphStyle.link_group_for(fields)
    end

    # The group's messages go under the linked row: keyed by the group, with
    # the attempted value of the first field that actually has an error (a
    # mixed group can have only one bad field; the others' values were fine).
    def render_invalid_group(row, values)
      group = Design::ParagraphStyle.link_group_for(values.keys)
      messages = values.keys.flat_map { |f| row.errors[f] }.uniq.presence || row.errors.full_messages
      attempted = values.find { |f, _| row.errors[f].any? }&.last || values.values.first
      render turbo_stream: panel_streams(field_errors: { group => messages }, attempted: { group => attempted.to_s }),
             status: :unprocessable_entity
    end

    def render_saved
      Design::ThemeDbExportService.new(@theme).export!
      render turbo_stream: panel_streams
    end

    # A derived size's edit: values (field → value, nil to clear) into size_overrides; a value
    # the size's rules already give clears the key, as a doc type's value equal to its parent
    # inherits. Problems the design file finds are a 422 under the field (or its 🔗 group).
    def write_size_override(values)
      rule = @sized.style_base(@document_design.doc_type).styles(@document_design.doc_type)[style_name] || {}
      written = values.to_h { |f, v| [ f, sized_value(f, v, rule[f]) ] }
      Design::SizeOverrides.new(@theme, @sized.key).set_style!(@document_design.doc_type, style_name, written)
      @sized = @sized.reloaded
      render turbo_stream: panel_streams
    rescue Design::SizeOverrides::Invalid => e
      group = Design::ParagraphStyle.link_group_for(values.keys)
      key = group || values.keys.first
      typed = group ? values.values.first : values[key]
      render turbo_stream: panel_streams(field_errors: { key => e.problems },
                                         attempted: { key => typed.is_a?(Hash) ? typed.to_json : typed.to_s }),
             status: :unprocessable_entity
    end

    # inherits_value?, as the default size's set_style_field!: a scaled field within
    # SCALED_TOLERANCE of the rule is the rule's value.
    def sized_value(field, value, rule)
      return nil if value.blank?

      Design::ParagraphStyle.inherits_value?(field, value, rule) ? nil : value
    end

    # The panel's content morphed in place, plus the preview unless more saves
    # are queued. The component is the stream content (render_in: no layout —
    # render_to_string would wrap it in the design layout).
    def panel_streams(**content)
      component = Design::Views::ParagraphStyles::StylePanelContent.new(
        document_design: @document_design, style_name: style_name, editable: editable?, sized: @sized, **content)
      streams = [ turbo_stream.replace("style-panel-content", component, method: :morph) ]
      streams << preview_frame_stream if render_preview?
      streams
    end

    # The style's endpoints, plus the preview frame's GET URL (in the panel's
    # preview mode), which autosave reloads when a failed save left it stale.
    def style_urls(preview_mode: panel_preview_mode)
      args = [ @theme, @paper_size, @document_design, style_name ]
      size = @sized&.key
      { field: helpers.field_theme_paper_size_document_design_style_path(*args, size: size),
        style: helpers.theme_paper_size_document_design_style_path(*args, size: size),
        push: helpers.push_theme_paper_size_document_design_style_path(*args, size: size),
        preview: helpers.preview_theme_paper_size_document_design_path(@theme, @paper_size, @document_design,
                                                                       preview_mode: preview_mode, size: size) }
    end

    # The panel embedded in the design editor: Back returns to the 단락정의
    # list inside the same frame.
    def embedded_panel
      Design::Views::ParagraphStyles::StylePanel.new(
        document_design: @document_design, style_name: style_name, urls: style_urls, editable: editable?,
        preview_mode: panel_preview_mode, back_frame: "properties_panel", sized: @sized,
        back_url: helpers.properties_panel_theme_paper_size_document_design_path(@theme, @paper_size, @document_design,
                                                                                tab: "typography", size: @sized&.key))
    end

    def new_style_form(name: nil, korean_name: nil, error: nil)
      Design::Views::ParagraphStyles::NewStyleForm.new(
        url: helpers.theme_paper_size_document_design_styles_path(@theme, @paper_size, @document_design),
        back_url: helpers.properties_panel_theme_paper_size_document_design_path(@theme, @paper_size, @document_design, tab: "typography"),
        name: name, korean_name: korean_name, error: error)
    end

    def new_style_error(name)
      if name.empty? then I18n.t("design.style_panel.errors.name_blank")
      elsif name.include?("/") || RESERVED_STYLE_NAMES.include?(name) then I18n.t("design.style_panel.errors.name_invalid")
      end
    end

    def editor_url
      helpers.edit_theme_paper_size_document_design_path(@theme, @paper_size, @document_design, tab: "typography", size: @sized&.key)
    end
  end
end
