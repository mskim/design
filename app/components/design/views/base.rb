module Design
  module Views
    class Base < Phlex::HTML
      include Phlex::Rails::Helpers::Routes
      include Phlex::Rails::Helpers::ButtonTo
      include Phlex::Rails::Helpers::TurboFrameTag
      include RubyUI

      # Render the host-registered actions for a slot. The block is re-bound to the
      # view context so host routes (main_app.*) resolve at render time.
      def render_host_actions(slot, context = nil)
        block = Design.config.actions.resolve(slot) or return
        Array(helpers.instance_exec(context, &block)).each { |d| render_action_descriptor(d) }
      end

      def render_action_descriptor(d)
        method = (d[:method] || :get).to_sym
        data = (d[:data] || {}).dup
        data[:turbo_confirm] = d[:confirm] if d[:confirm]
        if method == :get
          a(href: d[:path], class: action_button_class, data: data) { d[:label] }
        else
          button_to(d[:label], d[:path], method: method, class: action_button_class, data: data)
        end
      end

      # Shared button styling — refined to match book_design's action buttons in a later task.
      def action_button_class = "inline-flex items-center gap-1 rounded-md px-3 py-1.5 text-sm font-medium border border-slate-300 hover:bg-slate-50"

      # Localized label for a doc_type (falls back to the raw key for unmapped types).
      def doc_type_label(doc_type) = I18n.t("design.doc_types.#{doc_type}", default: doc_type)

      # Generate (cached) the preview for a document design and emit an <img>; if
      # generation fails or args are missing, yield the fallback block (e.g. a
      # placeholder). Generation shells out to PreviewService (matches book_design's
      # generate-on-render); the PreviewService fingerprint cache skips unchanged designs.
      # sized: a derived size (Design::SizedView): its materialized design's preview, and the
      # img asks preview_jpg for that size.
      # No `t:` cache-buster — stable JPG URL (browser caches; a fingerprint buster is a
      # deferred perf follow-up).
      def design_preview_img(theme, paper_size, document_design, img_class:, sized: nil, &fallback)
        ok = paper_size && document_design && preview_for(document_design, paper_size, sized).generate[:success]
        if ok
          img(src: helpers.preview_jpg_theme_paper_size_document_design_path(theme, paper_size, document_design, size: sized&.key),
              alt: document_design.doc_type, class: img_class)
        elsif fallback
          fallback.call
        end
      end

      def preview_for(document_design, paper_size, sized)
        return sized.preview_service(document_design.doc_type) if sized

        Design::PreviewService.new(document_design, paper_size: paper_size)
      end

      # A page shown at a derived size (spec 2026-12-19 §6): what is set here for this size
      # only, and what stays the default size's.
      def derived_size_note(sized)
        p(class: "rounded border border-amber-300 bg-amber-50 px-3 py-2 text-xs text-amber-700",
          data: { derived_size_note: sized.key }) do
          I18n.t("design.sizes.derived_note", size: sized.label, default_size: sized.default_label)
        end
      end

      # The open book-tree groups for this browser (Design::Views::BookTree). A bare
      # render (component tests) has no view context/request, hence no cookie: the default.
      def open_matter_keys
        @open_matter_keys ||= begin
          ctx = helpers
          BookTree.open_keys(ctx.respond_to?(:request) ? ctx.request.cookies[BookTree::COOKIE] : nil)
        end
      end

      # Studio chrome convenience. The body block must be passed to render(...) and
      # consumed via yield inside Shell#view_template — a block stored at .new and
      # invoked later renders nothing in Phlex 2.4.1.
      def shell(**opts, &block) = render(Design::Views::Shell.new(**opts), &block)

      # The studio's left rail (see Design::Views::Sidebar). Pass the result as
      # shell(sidebar: ...). size_url builds the same page at another size; size is the derived
      # size in view (nil at the default size).
      def theme_sidebar(theme, paper_size, current: nil, size_url: nil, size: nil)
        Design::Views::Sidebar.new(theme:, paper_size:, current:, size_url:, size:)
      end

      # size_url for pages scoped to one document design: the same doc type's editor at that
      # size (on the theme's default size, whose design every size is), else the overview there.
      def design_size_url(theme, document_design)
        lambda do |key|
          ps = theme.default_paper_size
          dd = ps == document_design.paper_size ? document_design : ps&.document_designs&.find_by(doc_type: document_design.doc_type)
          dd ? helpers.edit_theme_paper_size_document_design_path(theme, ps, dd, size: key) : helpers.theme_path(theme, size: key)
        end
      end

      # Rail for pages scoped to one document design: that design highlighted, and size
      # switching via design_size_url.
      def design_sidebar(theme, paper_size, document_design, size: nil)
        theme_sidebar(theme, paper_size, current: { kind: :document_design, id: document_design.id },
                      size_url: design_size_url(theme, document_design), size: size)
      end
    end
  end
end
