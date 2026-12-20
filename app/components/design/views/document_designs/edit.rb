module Design
  module Views
    module DocumentDesigns
      class Edit < Design::Views::Base
        # tab: the properties panel's open tab (see PropertiesPanel::TABS). sized: a derived
        # size (Design::SizedView): the page shows and edits that size (spec 2026-12-19 §6).
        def initialize(theme:, paper_size:, document_design:, paragraph_styles:, editable: true, tab: nil, sized: nil)
          @theme = theme
          @paper_size = paper_size
          @document_design = document_design
          @paragraph_styles = paragraph_styles
          @editable = editable
          @tab = tab
          @sized = sized
        end

        def view_template
          # Host buttons for this design (book_design: its sample as .designcraft / IDML) — the
          # default size's, at any size.
          shell(title: page_title, action_slot: :document_design_edit,
                action_context: { theme: @theme, paper_size: @paper_size, document_design: @document_design },
                sidebar: design_sidebar(@theme, @paper_size, @document_design, size: @sized&.key)) do
            div(class: "px-6 py-8 flex flex-col gap-8") do
              render Design::Views::DocumentDesigns::EditorToolbar.new(
                theme: @theme, paper_size: @paper_size, document_design: @document_design, sized: @sized
              )

              h1(class: "text-2xl font-semibold text-slate-900") { page_title }
              derived_size_note(@sized) if @sized

              div(class: "flex flex-col lg:flex-row gap-6") do
                div(class: "flex-1 min-w-0") do
                  render PreviewSection.new(theme: @theme, document_design: @document_design,
                                            preview_url: helpers.preview_theme_paper_size_document_design_path(
                                              @theme, @paper_size, @document_design, size: @sized&.key),
                                            size: @sized&.key)
                end
                div(class: "lg:w-[28rem] lg:shrink-0") { render Design::Views::DocumentDesigns::PropertiesPanel.new(theme: @theme, paper_size: @paper_size, document_design: @document_design, editable: @editable, tab: @tab, sized: @sized) }
              end
            end
          end
        end

        private

        def page_title
          label = doc_type_label(@document_design.doc_type)
          @sized ? "#{label} · #{@sized.label}" : label
        end
      end
    end
  end
end
