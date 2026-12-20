module Design
  class ThemesController < Design::ApplicationController
    include Design::SizedRequest

    before_action :set_theme, only: [ :show, :edit, :update, :destroy, :clone ]
    before_action :set_size, only: :show

    def index
      @themes = Design::Theme.starter_themes.order(:name)
      render Design::Views::Themes::Index.new(themes: @themes)
    end

    def show
      @paper_sizes = @theme.paper_sizes.order(:id)
      @selected_paper_size = @paper_sizes.find_by(id: params[:paper_size_id]) || @theme.default_paper_size || @paper_sizes.first
      # A derived size is the default size's design at another size; a legacy second row has none.
      return head(:not_found) if @sized && @selected_paper_size != @theme.default_paper_size

      @document_designs = @selected_paper_size ? @selected_paper_size.document_designs.to_a : []
      render Design::Views::Themes::Show.new(
        theme: @theme, paper_sizes: @paper_sizes,
        selected_paper_size: @selected_paper_size, document_designs: @document_designs, sized: @sized
      )
    end

    def new
      render Design::Views::Themes::Form.new(theme: Design::Theme.new(locale: I18n.locale.to_s))
    end

    def create
      @theme = Design::Theme.new(theme_params.merge(user: Design.current_user))
      if @theme.save
        redirect_to theme_path(@theme), notice: t("design.themes.created_notice", name: @theme.name)
      else
        render Design::Views::Themes::Form.new(theme: @theme), status: :unprocessable_entity
      end
    end

    def edit
      return head :forbidden unless @theme.editable_by?(Design.current_user)
      render Design::Views::Themes::Form.new(theme: @theme)
    end

    def update
      return head :forbidden unless @theme.editable_by?(Design.current_user)

      if @theme.update(theme_params)
        redirect_to themes_path, notice: t("design.themes.renamed_notice", name: @theme.name)
      else
        redirect_to themes_path, alert: @theme.errors.full_messages.to_sentence
      end
    end

    def clone
      new_theme = Design::ThemeCloneService.new(@theme, user: Design.current_user, name: params[:name]).clone
      Design::ThemeDbExportService.new(new_theme).export!
      redirect_to theme_path(new_theme), notice: t("design.themes.cloned_notice", name: new_theme.name)
    end

    def destroy
      if @theme.editable_by?(Design.current_user)
        @theme.destroy
        redirect_to themes_path, notice: t("design.themes.deleted_notice")
      else
        head :forbidden
      end
    end

    private

    def theme_params
      permitted = params.require(:theme).permit(:name, :description, :locale, :base_body_font, :base_body_font_size,
                                                :base_heading_font, :default_table_style, book_types: [])
      permitted[:book_types] = permitted[:book_types].compact_blank if permitted.key?(:book_types)
      permitted
    end
  end
end
