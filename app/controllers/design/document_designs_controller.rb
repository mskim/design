module Design
  class DocumentDesignsController < Design::ApplicationController
    include Design::DocumentDesignEditing
    include Design::SizedRequest

    before_action :set_theme
    before_action :set_paper_size
    before_action :set_document_design
    before_action :set_size
    before_action :ensure_theme_editable, except: [ :preview_jpg ]
    # The tabs form (layout, heading elements, header/footer) is the default size's (spec §6, 1c).
    before_action :default_size_only, only: [ :update ]

    def edit
      @paragraph_styles = @document_design.paragraph_styles.order(:name)
      render Design::Views::DocumentDesigns::Edit.new(theme: @theme, paper_size: @paper_size, document_design: @document_design, paragraph_styles: @paragraph_styles, editable: editable?, tab: params[:tab], sized: @sized)
    end

    def update
      removals = picture_removals
      if @document_design.update(document_design_params)
        removals.each { @document_design.public_send(it).purge_later }
        save_logo_style
        Design::ThemeDbExportService.new(@theme).export!
        redirect_to helpers.edit_theme_paper_size_document_design_path(@theme, @paper_size, @document_design), notice: "Document design updated."
      else
        render Design::Views::DocumentDesigns::Edit.new(theme: @theme, paper_size: @paper_size, document_design: @document_design, paragraph_styles: @document_design.paragraph_styles.order(:name), editable: editable?), status: :unprocessable_entity
      end
    end

    private

    def set_paper_size
      @paper_size = @theme.paper_sizes.find(params[:paper_size_id])
    end

    def set_document_design
      @document_design = @paper_size.document_designs.find(params[:document_design_id] || params[:id])
    end

    # preview_jpg answers an <img>, never a page to go back from (Design::SizedRequest).
    def size_unavailable_page? = super && action_name != "preview_jpg"
  end
end
