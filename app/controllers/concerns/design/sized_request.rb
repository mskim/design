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

    # The draft can't be resolved at the size (its design.yml is invalid). A page goes back to
    # the default size (its other params kept) saying why; a turbo frame is a 422 saying why in
    # the frame, and an image or a write a plain 422 — never the default size's content in the
    # size's place (a style panel served that way would write the default size's rows).
    # rescue_from runs after around_action has finished, so the locale is switched again here.
    def size_unavailable(error)
      switch_design_locale do
        message = I18n.t("design.sizes.unavailable", problems: error.message)
        if size_unavailable_page?
          query = request.query_parameters.except("size").to_query.presence
          redirect_to [ request.path, query ].compact.join("?"), alert: message
        elsif turbo_frame_request?
          render Design::Views::FrameError.new(frame_id: request.headers["Turbo-Frame"], message: message),
                 layout: false, status: :unprocessable_entity
        else
          render plain: message, status: :unprocessable_entity
        end
      end
    end

    # A top-level page navigation. A controller with a GET that answers something else (an
    # image: browsers' <img> Accept is read as HTML) says so by overriding this.
    def size_unavailable_page? = request.get? && request.format.html? && !turbo_frame_request?
  end
end
