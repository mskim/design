module Design
  # A derived size on the studio's URLs (spec 2026-12-19 §6): `size=<key>` ("210x297") on the
  # theme overview, the design editor and its panel, and the style, page and preview endpoints.
  # No size, or the default size's key, is the default size exactly as before (@sized nil). A
  # size the theme doesn't offer is a 404, and so is a derived size on any paper size but the
  # theme's default (a legacy second size row: a derived size is the default size's design).
  module SizedRequest
    extend ActiveSupport::Concern

    included do
      rescue_from Design::SizedView::Unavailable, with: :size_unavailable
    end

    private

    # before_action, after @theme (and @paper_size where the route has one).
    def set_size
      @sized = Design::SizedView.for(@theme, params[:size])
      head :not_found if @sized && @paper_size && @paper_size.id != @theme.default_paper_size&.id
    rescue Design::SizedView::NotOffered
      head :not_found
    end

    # before_action for what only the default size edits: layout, heading elements, objects,
    # and creating, destroying and pushing styles.
    def default_size_only
      head :forbidden if @sized
    end

    # The draft can't be resolved at the size (its design.yml is invalid): a page goes back to
    # the default size saying why; a write is a 422.
    def size_unavailable(error)
      message = I18n.t("design.sizes.unavailable", problems: error.message)
      request.get? ? redirect_to(request.path, alert: message) : render(plain: message, status: :unprocessable_entity)
    end
  end
end
