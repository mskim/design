module Design
  module Views
    module DocumentDesigns
      class PropertiesPanel < Design::Views::Base
        include Design::Views::FieldGroups
        register_element :turbo_frame

        TABS = %w[layout typography header_footer].freeze

        # tab: the tab open on render (Back from a style panel → "typography");
        # anything unknown opens 레이아웃.
        # sized: a derived size (Design::SizedView, spec 2026-12-19 §6). The Page section and
        # the paragraph styles edit that size (editable as the theme is); the tabs form —
        # layout, heading elements, objects, header/footer — is the default size's: read-only,
        # no Save, a note naming the default size.
        def initialize(theme:, paper_size:, document_design:, editable: true, tab: nil, sized: nil)
          @theme = theme
          @paper_size = paper_size
          @document_design = document_design
          @sized = sized
          @inspector_editable = editable
          @editable = editable && sized.nil?
          @tab = TABS.include?(tab) ? tab : "layout"
        end

        def view_template
          turbo_frame(id: "properties_panel") do
            div(class: "w-full border-l flex flex-col max-h-screen") do
              render_header
              render_form_body
              # The Page and Object sections' controls point at these (form=) so
              # the tabs form above never sends them; neither is ever submitted.
              form(id: PageSectionContent::FORM_ID, hidden: true, data: { turbo: "false" })
              form(id: ObjectSectionContent::FORM_ID, hidden: true, data: { turbo: "false" }) if object_section?
            end
          end
        end

        private

        def render_header
          div(class: "shrink-0 flex items-center gap-2 px-4 py-2.5 border-b bg-slate-50") do
            h2(class: "text-sm font-semibold") { @document_design.doc_type.tr("_", " ").titleize }
            span(class: "text-xs text-muted-foreground") { I18n.t("design.properties_panel.design_properties") }
          end
        end

        def render_form_body
          form(
            action: form_action_url,
            method: "post",
            enctype: "multipart/form-data",
            class: "flex-1 overflow-y-auto",
            data: {
              controller: "design--live-preview",
              "design--live-preview-preview-url-value": preview_url,
              action: "input->design--live-preview#scheduleUpdate change->design--live-preview#scheduleUpdate"
            }
          ) do
            input(type: "hidden", name: "_method", value: "patch")
            input(type: "hidden", name: "authenticity_token", value: csrf_token)

            div(class: "p-4 space-y-3") do
              edit_at_default_note if @sized
              render RubyUI::Tabs.new(default: @tab) do
                render RubyUI::TabsList.new(class: "w-full") do
                  render RubyUI::TabsTrigger.new(value: "layout") { I18n.t("design.properties_panel.layout") }
                  render RubyUI::TabsTrigger.new(value: "typography") { I18n.t("design.properties_panel.typography") }
                  render RubyUI::TabsTrigger.new(value: "header_footer") { I18n.t("design.properties_panel.header_footer") }
                end

                render RubyUI::TabsContent.new(value: "layout") do
                  render_layout_tab
                end

                render RubyUI::TabsContent.new(value: "typography") do
                  render_typography_tab
                end

                render RubyUI::TabsContent.new(value: "header_footer") do
                  render_header_footer_tab
                end
              end

              if @editable
                div(class: "pt-2") do
                  button(
                    type: "submit",
                    class: "inline-flex w-full items-center justify-center rounded bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-700"
                  ) { I18n.t("design.shared.save") }
                end
              end
            end
          end
        end

        def edit_at_default_note
          p(class: "text-xs text-slate-500", data: { edit_at_default: true }) do
            I18n.t("design.sizes.edit_at_default", default_size: @sized.default_label)
          end
        end

        # --------------- Layout Tab ---------------

        def render_layout_tab
          div(class: "pt-2") do
            render PageSection.new(document_design: @document_design, urls: page_urls, editable: @inspector_editable, sized: @sized)
            group_box("basic", I18n.t("design.properties_panel.layout")) do
              rows do
                number_field(I18n.t("design.properties_panel.heading_lines"), :heading_height_in_lines, unit: :lines)
                select_field(I18n.t("design.properties_panel.heading_v_align"), :heading_v_align, %w[center top bottom], i18n_scope: "v_align")
                if @document_design.doc_type == "toc"
                  select_field(I18n.t("design.properties_panel.toc_v_align"), :toc_v_align, %w[bottom center top], i18n_scope: "v_align")
                  if @document_design.has_attribute?(:toc_part_indent)
                    number_field(I18n.t("design.properties_panel.toc_part_indent"), :toc_part_indent, unit: :pt, step: 0.5,
                                 placeholder: Design::DocumentDesign::TOC_PART_INDENT_DEFAULT,
                                 min: Design::DocumentDesign::TOC_PART_INDENT.min, max: Design::DocumentDesign::TOC_PART_INDENT.max)
                  end
                end
              end
            end
            heading_elements_section
            heading_background_section
            render_object_section
            render_cover_text_box_section if COVER_TEXT_BOX_TYPES.include?(@document_design.doc_type)
            render_page_bg_section
            render_page_picture_section if page_picture?
            render_document_cover_section
            render_image_opacity_section if Design::DocumentDesign::COVER_PANEL_TYPES.include?(@document_design.doc_type)
            render_logo_section if Design::LogoSpot::DOC_TYPES.include?(@document_design.doc_type)
          end
        end

        def render_image_opacity_section
          group_box("fill", I18n.t("design.properties_panel.image_opacity")) do
            rows do
              number_field(I18n.t("design.properties_panel.image_opacity"), :image_opacity, unit: :percent, min: 0, max: 100)
            end
          end
        end

        # Where the book's logo goes (spec 2026-12-21 §4.2, Design::LogoSpot): its box in mm, and,
        # but on the spine (always centred at its foot), the page type's `logo` style (alignment,
        # spacing), saved as that style's fields.
        def render_logo_section
          group_box("space", I18n.t("design.properties_panel.logo")) do
            rows do
              number_field(I18n.t("design.properties_panel.logo_width"), :logo_width, step: "0.1", unit: :mm, placeholder: Design::LogoSpot::DEFAULT_MM)
              number_field(I18n.t("design.properties_panel.logo_height"), :logo_height, step: "0.1", unit: :mm, placeholder: Design::LogoSpot::DEFAULT_MM)
            end
            if Design::LogoSpot::STYLED_DOC_TYPES.include?(@document_design.doc_type)
              rows do
                logo_align_field
                logo_space_field(:space_before)
                logo_space_field(:space_after)
              end
            end
          end
        end

        # The page type's own `logo` style row (nil until a field is set).
        def logo_style = @logo_style ||= @document_design.paragraph_styles.find { it.name == "logo" }

        def logo_align_field
          field_row(I18n.t("design.properties_panel.logo_align")) do
            select(name: "logo_style[text_align]", class: CONTROL, **disabled_attr) do
              current = logo_style&.text_align.to_s
              current = "left" if current == "justify" # as LogoSpot places it: a Save keeps it
              option(value: "", selected: current.empty?) { I18n.t("design.properties_panel.logo_align_default") }
              Design::LogoSpot::ALIGNS.each do |align|
                option(value: align, selected: align == current) { I18n.t("design.options.text_align.#{align}") }
              end
            end
          end
        end

        def logo_space_field(field)
          render Design::Views::Inputs::NumberField.new(
            name: "logo_style[#{field}]", value: field_value(logo_style&.public_send(field)),
            label: I18n.t("design.properties_panel.logo_#{field}"), unit: :pt, step: 0.5, min: 0,
            layout: :inline, disabled: disabled_attr[:disabled] == true)
        end

        ANCHOR_LABELS = {
          1 => "1 — Top Left", 2 => "2 — Top Center", 3 => "3 — Top Right",
          4 => "4 — Mid Left", 5 => "5 — Center",     6 => "6 — Mid Right",
          7 => "7 — Bottom Left", 8 => "8 — Bottom Center", 9 => "9 — Bottom Right"
        }.freeze

        # The cover panels whose renderers still read text_box_* straight off the
        # theme (TitlePageRenderer#compute_heading_box, SenecaRenderer
        # #compute_text_center). They keep the plain controls in the tabs form
        # until the studio previews covers with the real cover renderers; the
        # inspector (ObjectSection) is for the doc types the studio can show.
        COVER_TEXT_BOX_TYPES = %w[front_page seneca].freeze

        def object_section?
          @document_design.object_fields.any?
        end

        def render_object_section
          return unless object_section?
          render ObjectSection.new(document_design: @document_design, urls: object_urls, editable: @editable)
        end

        def render_cover_text_box_section
          group_box("space", I18n.t("design.properties_panel.text_box_position")) do
            div do
              label(class: "block text-xs font-medium mb-0.5 text-slate-600") { I18n.t("design.properties_panel.anchor_position") }
              select(
                name: "document_design[text_box_anchor_position]",
                class: "w-full rounded border border-slate-300 bg-white px-2 py-1 text-sm",
                **disabled_attr
              ) do
                option(value: "", selected: @document_design.text_box_anchor_position.nil?) { I18n.t("design.properties_panel.anchor_default") }
                ANCHOR_LABELS.each do |val, label_text|
                  option(value: val.to_s, selected: @document_design.text_box_anchor_position == val) { label_text }
                end
              end
            end
            div(class: "mt-2 grid grid-cols-2 gap-2") do
              number_field(I18n.t("design.properties_panel.grid_width"), :text_box_grid_width, placeholder: 4, min: 1, max: 12, layout: :stacked)
              number_field(I18n.t("design.properties_panel.grid_height"), :text_box_grid_height, placeholder: 6, min: 1, max: 12, layout: :stacked)
            end
          end
        end

        def render_page_bg_section
          group_box("fill", I18n.t("design.properties_panel.page_background")) do
            color_input(I18n.t("design.properties_panel.background_color"), :page_bg_color)
            p(class: "text-xs text-slate-500 mt-1") { I18n.t("design.properties_panel.page_background_hint") }
          end
        end

        def render_document_cover_section
          group_box("border", I18n.t("design.properties_panel.document_cover")) do
            div(data: { controller: "design--toggle-visibility" }) do
              label(class: "flex items-center gap-2 text-sm text-slate-700") do
                input(type: "hidden", name: "document_design[has_document_cover]", value: "0")
                input(
                  type: "checkbox",
                  name: "document_design[has_document_cover]",
                  value: "1",
                  checked: @document_design.has_document_cover?,
                  class: "rounded border-slate-300",
                  data: { action: "change->design--toggle-visibility#toggle" },
                  **disabled_attr
                )
                plain I18n.t("design.properties_panel.has_document_cover")
              end
              div(
                class: @document_design.has_document_cover? ? "mt-2" : "hidden",
                data: { "design--toggle-visibility-target": "content" }
              ) do
                label(class: "block text-xs font-medium mb-0.5 text-slate-600") { I18n.t("design.properties_panel.cover_type") }
                select(
                  name: "document_design[cover_type]",
                  class: "w-full rounded border border-slate-300 bg-white px-2 py-1 text-sm",
                  **disabled_attr
                ) do
                  Design::DocumentDesign::COVER_TYPES.each do |ct|
                    option(value: ct, selected: @document_design.cover_type == ct) { ct.tr("_", " ").titleize }
                  end
                end
              end
            end
          end
        end

        # --------------- Typography Tab ---------------

        def render_typography_tab
          style_order = %w[title subtitle author publisher h2 h3 h4 h5 h6 body]
          # The `logo` style is the logo section's (render_logo_section): no row here.
          own_by_name = @document_design.paragraph_styles.reject { it.name == "logo" }.index_by(&:name)
          # Scope the list to the styles this doc_type actually uses (e.g. a TOC
          # doesn't show wing_*/cover_*/seneca_*). Always keep styles that already
          # have a row on this doc type so existing edits stay visible.
          relevant = @document_design.relevant_style_names
          merged = @document_design.merged_paragraph_styles.select { |s|
            relevant.include?(s.name) || own_by_name.key?(s.name)
          }.sort_by { |s|
            idx = style_order.index(s.name)
            idx ? [ 0, idx ] : [ 1, s.name ]
          }

          sized_names = @sized ? @sized.overridden_styles(@document_design.doc_type) : []

          div(class: "space-y-3 pt-4") do
            merged.each do |style|
              own = own_by_name[style.name]
              changed = own && Design::ParagraphStyle::STYLE_FIELDS.any? { |f| !own[f].nil? }
              div(class: "flex items-center justify-between py-1.5 border-b", data: { style_row: style.name }) do
                div do
                  span(class: "text-sm font-medium") { style.name }
                  if @sized
                    if sized_names.include?(style.name)
                      span(class: "ml-0.5 text-sm font-semibold text-amber-700", title: I18n.t("design.sizes.only", size: @sized.label),
                           data: { size_marker: true }) { "+" }
                    end
                  elsif changed
                    span(class: "ml-0.5 text-sm font-semibold text-blue-600", title: I18n.t("design.style_panel.has_changes"),
                         data: { changed_marker: true }) { "+" }
                  end
                  span(class: "text-xs text-slate-500 ml-2") { style.korean_name } if style.korean_name.present?
                end
                if @inspector_editable
                  a(href: typography_style_url(style.name), data: { turbo_frame: "properties_panel" },
                    class: "text-xs text-blue-600 hover:underline") { I18n.t("design.properties_panel.edit") }
                end
              end
            end

            if @editable
              a(href: typography_new_style_url, data: { turbo_frame: "properties_panel" }) do
                render RubyUI::Button.new(variant: :outline, size: :sm, class: "w-full mt-2") { I18n.t("design.properties_panel.add_style") }
              end
            end
          end
        end

        def typography_style_url(name)
          helpers.theme_paper_size_document_design_style_path(@theme, @paper_size, @document_design, name, size: @sized&.key)
        end

        def typography_new_style_url
          helpers.new_theme_paper_size_document_design_style_path(@theme, @paper_size, @document_design)
        end

        # --------------- Header/Footer Tab ---------------

        def render_header_footer_tab
          div(class: "pt-2") do
            header_footer_section
          end
        end

        # --------------- Existing engine sections (ported from FormPanel) ---------------

        def heading_elements_section
          group_box("type_text", I18n.t("design.properties_panel.heading_elements")) do
            div(class: "flex flex-col gap-2",
                data: { controller: "design--heading-elements" }) do
            div(data: { "design--heading-elements-target": "list" }) do
              @document_design.heading_elements.to_a.each_with_index { |el, idx| heading_element_row(el, idx) }
            end
            div(class: "flex gap-2 mt-2") do
              select(
                class: "min-w-0 flex-1 rounded border border-slate-300 px-2 py-1.5 text-sm",
                data: { "design--heading-elements-target": "typeSelect" },
                **disabled_attr
              ) do
                Design::HeadingElement::ELEMENT_TYPES.each { |etype| option(value: etype) { etype.capitalize } }
              end
              unless @editable
                button(
                  type: "button",
                  class: "px-3 py-1.5 text-xs font-medium rounded bg-slate-100 border border-slate-300 opacity-50 cursor-not-allowed",
                  disabled: true
                ) { I18n.t("design.properties_panel.add") }
              else
                button(
                  type: "button",
                  class: "px-3 py-1.5 text-xs font-medium rounded bg-slate-100 border border-slate-300 hover:bg-slate-200",
                  data: { action: "design--heading-elements#add" }
                ) { I18n.t("design.properties_panel.add") }
              end
            end
              div(hidden: true, data: { "design--heading-elements-target": "template" }) { heading_element_row(nil, "IDX") }
            end
          end
        end

        def heading_element_row(el, idx)
          prefix = "document_design[heading_elements_attributes][#{idx}]"
          div(class: "flex items-center gap-2 py-1.5 border-b border-slate-200 group",
              data: { "design--heading-elements-target": "row" }) do
            span(class: "cursor-grab text-slate-400",
                 data: { action: "mousedown->design--heading-elements#dragStart" }) { "☰" }
            span(class: "text-sm font-medium w-20") { (el&.element_type || "title").capitalize }
            input(type: "hidden", name: "#{prefix}[id]", value: el.id.to_s) if el&.persisted?
            input(type: "hidden", name: "#{prefix}[element_type]", value: el&.element_type || "title",
                  data: { "design--heading-elements-target": "elementType" })
            input(type: "hidden", name: "#{prefix}[position]", value: idx.to_s,
                  data: { "design--heading-elements-target": "position" })
            input(type: "hidden", name: "#{prefix}[_destroy]", value: "0",
                  data: { "design--heading-elements-target": "destroy" })
            span(class: "text-xs text-slate-400") { "→" }
            input(
              type: "text",
              name: "#{prefix}[style_name]",
              value: el&.style_name || "title",
              placeholder: "style name",
              class: "min-w-0 flex-1 rounded border border-slate-300 px-2 py-1 text-xs",
              data: { "design--heading-elements-target": "styleName" },
              **disabled_attr
            )
            button(
              type: "button",
              class: "text-red-400 hover:text-red-600 opacity-0 group-hover:opacity-100 transition-opacity",
              data: @editable ? { action: "design--heading-elements#remove" } : {},
              **disabled_attr
            ) { "✕" }
          end
        end

        # The page type's full-page background picture (spec 2026-12-21 §6), except on cover pieces.
        def page_picture? = !Design::DocumentDesign::PAGE_BACKGROUND_EXCLUDED.include?(@document_design.doc_type)

        def render_page_picture_section
          group_box("fill", I18n.t("design.properties_panel.page_picture")) do
            picture_field(:page_bg_image)
            if pictures_here? && Design::DocumentDesign.page_background_columns?
              div(class: "mt-2") do
                rows do
                  select_field(I18n.t("design.properties_panel.page_bg_pages"), :page_bg_pages, Design::DocumentDesign::PAGE_BG_PAGES, i18n_scope: "page_bg_pages")
                  select_field(I18n.t("design.properties_panel.page_bg_fit"), :page_bg_fit, Design::DocumentDesign::PAGE_BG_FITS, i18n_scope: "page_bg_fit")
                  number_field(I18n.t("design.properties_panel.page_bg_opacity"), :page_bg_opacity, unit: :percent, min: 0, max: 100)
                end
              end
            end
          end
        end

        # Pictures are the whole design's (spec 2026-12-21 §4.2): set on the default size's rows,
        # the ones design.yml is written from. A legacy theme's other size says where to set them.
        def pictures_here? = @paper_size.default_size?

        # A picture's upload (the four formats), its current file, a note when it can't be read
        # (Check reports it) and a box to remove it: only for a saved picture (a save that failed
        # leaves its upload attached in memory, never stored).
        def picture_field(key)
          unless pictures_here?
            p(class: "text-xs text-slate-500", data: { pictures_default_size: true }) { I18n.t("design.properties_panel.pictures_default_size_only") }
            return
          end

          input(type: "file", name: "document_design[#{key}]", accept: Design::BookDesignFile::Pictures::ACCEPT,
                class: "w-full text-xs", **disabled_attr)
          picture = @document_design.public_send(key)
          return unless picture.attached? && picture.attachment.persisted?

          p(class: "text-xs text-slate-500 mt-1") { I18n.t("design.properties_panel.current_image", filename: picture.filename) }
          unless @document_design.picture_path(key)
            p(class: "text-xs text-red-600 mt-1", data: { picture_unreadable: key.to_s }) { I18n.t("design.properties_panel.picture_unreadable") }
          end
          label(class: "flex items-center gap-2 text-xs text-slate-600 mt-1") do
            input(type: "checkbox", name: "document_design[remove_#{key}]", value: "1", **disabled_attr)
            plain I18n.t("design.properties_panel.remove_image")
          end
        end

        def heading_background_section
          current = @document_design.heading_bg_type || "color"
          group_box("bold", I18n.t("design.properties_panel.heading_background")) do
            div(class: "flex flex-col gap-3",
                data: { controller: "design--heading-bg" }) do
            div(class: "flex gap-3") do
              %w[color image gradient].each do |bg_type|
                label(class: "flex items-center gap-1 text-xs cursor-pointer") do
                  input(
                    type: "radio",
                    name: "document_design[heading_bg_type]",
                    value: bg_type,
                    checked: current == bg_type,
                    data: { action: "design--heading-bg#typeChanged", "design--heading-bg-target": "typeRadio" },
                    **disabled_attr
                  )
                  plain I18n.t("design.options.bg_type.#{bg_type}")
                end
              end
            end
            div(class: current == "color" ? "" : "hidden",
                data: { "design--heading-bg-target": "colorFields" }) do
              color_input(I18n.t("design.properties_panel.color"), :heading_bg_color, default: "white")
            end
            div(class: current == "image" ? "" : "hidden",
                data: { "design--heading-bg-target": "imageFields" }) do
              label(class: "block text-xs font-medium mb-1 text-slate-600") { I18n.t("design.properties_panel.image") }
              picture_field(:heading_bg_image)
            end
            div(class: current == "gradient" ? "" : "hidden",
                data: { "design--heading-bg-target": "gradientFields" }) do
              div(class: "grid grid-cols-2 gap-2") do
                color_input(I18n.t("design.properties_panel.gradient_start"), :heading_bg_gradient_start, default: "#ffffff", formats: [ :hex ])
                color_input(I18n.t("design.properties_panel.gradient_end"), :heading_bg_gradient_end, default: "#000000", formats: [ :hex ])
              end
              render Design::Views::Inputs::NumberField.new(
                name: "document_design[heading_bg_gradient_angle]", value: field_value(@document_design.heading_bg_gradient_angle || 0),
                label: I18n.t("design.properties_panel.angle"), unit: :none, step: 1, min: 0, max: 360, layout: :stacked,
                disabled: disabled_attr[:disabled] == true)
            end
            end
          end
        end

        # Toggles in their own box, then one box per header/footer slot.
        def header_footer_section
          group_box("basic", I18n.t("design.properties_panel.header_footer")) do
            div(class: "flex flex-wrap gap-x-4 gap-y-2") do
              checkbox_field(I18n.t("design.properties_panel.header"), :has_header)
              checkbox_field(I18n.t("design.properties_panel.footer"), :has_footer)
              checkbox_field(I18n.t("design.properties_panel.show_on_first_page"), :show_header_footer_on_first_page)
            end
          end
          header_footer_slot(I18n.t("design.properties_panel.header_left"),  :header_left, "sky")
          header_footer_slot(I18n.t("design.properties_panel.header_right"), :header_right, "teal")
          header_footer_slot(I18n.t("design.properties_panel.footer_left"),  :footer_left, "indigo")
          header_footer_slot(I18n.t("design.properties_panel.footer_right"), :footer_right, "rose")
        end

        def header_footer_slot(label_text, slot_prefix, tint)
          group_box(tint, label_text) do
            rows do
              number_field(I18n.t("design.properties_panel.y_offset"), :"#{slot_prefix}_y_offset", step: "0.1", unit: :mm)
              text_field(I18n.t("design.properties_panel.content"), :"#{slot_prefix}_content_string", span: true)
            end
          end
        end

        # --------------- Field helpers (ported from FormPanel, extended with disabled support) ---------------

        def number_field(label_text, attr, step: nil, placeholder: nil, unit: :none, min: nil, max: nil, layout: :inline)
          render Design::Views::Inputs::NumberField.new(
            name: "document_design[#{attr}]", value: field_value(@document_design.public_send(attr)),
            label: label_text, unit: unit, step: (step || 1).to_f, min: min, max: max,
            placeholder: (field_value(placeholder) if placeholder), layout: layout,
            disabled: disabled_attr[:disabled] == true)
        end

        def color_input(label_text, attr, default: nil, formats: [ :cmyk, :hex ])
          render Design::Views::Inputs::ColorField.new(
            name: "document_design[#{attr}]", value: @document_design.public_send(attr) || default,
            label: label_text, layout: :stacked, formats: formats, disabled: disabled_attr[:disabled] == true)
        end

        def text_field(label_text, attr, span: false)
          field_row(label_text, span: span) do
            input(type: "text", name: "document_design[#{attr}]",
                  value: field_value(@document_design.public_send(attr)), class: CONTROL, **disabled_attr)
          end
        end

        def select_field(label_text, attr, options, i18n_scope: nil)
          field_row(label_text) do
            select(name: "document_design[#{attr}]", class: CONTROL, **disabled_attr) do
              current = @document_design.public_send(attr)
              options.each do |opt|
                label = i18n_scope ? I18n.t("design.options.#{i18n_scope}.#{opt}") : opt
                option(value: opt, selected: opt == current) { label }
              end
            end
          end
        end

        def checkbox_field(label_text, attr)
          label(class: "flex items-center gap-2 text-sm text-slate-700") do
            input(type: "hidden", name: "document_design[#{attr}]", value: "0")
            input(
              type: "checkbox",
              name: "document_design[#{attr}]",
              value: "1",
              checked: @document_design.public_send(attr),
              **disabled_attr
            )
            plain label_text
          end
        end

        def field_value(value)
          case value
          when nil then nil
          when BigDecimal then value.to_s("F")
          else value.to_s
          end
        end

        def disabled_attr
          @editable ? {} : { disabled: true }
        end

        # URL helpers — isolated so tests can override with define_singleton_method stubs
        def form_action_url
          helpers.theme_paper_size_document_design_path(@theme, @paper_size, @document_design, size: @sized&.key)
        end

        def preview_url
          helpers.preview_theme_paper_size_document_design_path(@theme, @paper_size, @document_design, size: @sized&.key)
        end

        def csrf_token
          helpers.form_authenticity_token
        end

        def page_urls
          { field: helpers.field_theme_paper_size_document_design_page_path(@theme, @paper_size, @document_design, size: @sized&.key),
            preview: preview_url,
            paper_size: helpers.edit_theme_paper_size_path(@theme, @paper_size, return_to: @document_design.id) }
        end

        def object_urls
          { field: helpers.field_theme_paper_size_document_design_object_path(@theme, @paper_size, @document_design),
            preview: preview_url }
        end
      end
    end
  end
end
