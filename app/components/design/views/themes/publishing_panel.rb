module Design
  module Views
    module Themes
      # The theme page's publishing box (spec 2026-12-19 §6): state, book types, Check and its
      # result (a grid of sizes × doc types), Publish, and for a published design Download and
      # Copy to new draft. While a check or publish runs (Theme#check_running?, #publish_running?:
      # not one gone stale), the page reloads itself (the design--reload controller).
      class PublishingPanel < Design::Views::Base
        RUNNING = %w[queued checking].freeze

        def initialize(theme:)
          @theme = theme
          @result = theme.check_result || {}
        end

        def view_template
          section(class: "rounded-lg border border-slate-200 bg-white p-4 flex flex-col gap-3",
                  data: { publishing: @theme.state, controller: ("design--reload" if running?) }) do
            div(class: "flex flex-wrap items-center gap-3") do
              RubyUI::Badge(variant: @theme.published? ? :green : :slate) { t("state.#{@theme.state}") }
              span(class: "text-sm text-slate-600") { book_types_line }
            end
            @theme.published? ? published_actions : draft_part
          end
        end

        private

        def t(key, **) = I18n.t("design.publishing.#{key}", **)

        def running? = @theme.check_running? || @theme.publish_running?

        # The design.yml the draft writes now, hashed once per render (nil when it can't be written).
        def current_sha
          return @current_sha if defined?(@current_sha)

          @current_sha = Design::ThemeCheck.design_sha256(@theme)
        end

        def book_types_line
          types = Array(@theme.book_types).map { I18n.t("design.book_types.#{it}", default: it) }
          types.any? ? "#{t('book_types')}: #{types.join(', ')}" : t("no_book_types")
        end

        def draft_part
          check_status
          div(class: "flex gap-3") do
            if @theme.editable_by?(Design.current_user)
              post_button(helpers.theme_check_path(@theme), t("run_check")) # always: it restarts a stuck run
              post_button(helpers.theme_publication_path(@theme), t("publish")) if publishable?
            end
          end
          check_grid if @result["status"] == "checked"
        end

        def publishable? = !@theme.publish_running? && Design::ThemePublisher.new(@theme).publishable?(current_sha)

        def check_status
          status = @result["status"]
          return p(class: "text-sm text-slate-500", data: { check_status: "none" }) { t("not_checked") } unless status

          if RUNNING.include?(status) && !@theme.check_running?
            p(class: "text-sm text-amber-700", data: { check_status: "stalled" }) { t("stalled") }
          elsif RUNNING.include?(status)
            p(class: "text-sm text-slate-600", data: { check_status: "running" }) { t("checking") }
          elsif status == "failed"
            p(class: "text-sm text-red-700", data: { check_status: "failed" }) { "#{t('check_failed')}: #{@result['error']}" }
          else
            p(class: "text-sm", data: { check_status: "checked" }) { summary }
          end
          if @theme.publish_running?
            p(class: "text-sm text-slate-600", data: { publish_status: "running" }) { t("publishing") }
          elsif @result["publishing"]
            p(class: "text-sm text-amber-700", data: { publish_status: "stalled" }) { t("stalled") }
          end
          p(class: "text-sm text-red-700") { "#{t('publish_failed')}: #{@result['publish_error']}" } if @result["publish_error"]
        end

        def summary
          errors, warnings = Array(@result["errors"]).size, Array(@result["warnings"]).size
          line = t("check_summary", errors: errors, warnings: warnings)
          changed_since_check? ? "#{line} — #{t('changed_since_check')}" : line
        end

        def changed_since_check? = @result["design_sha256"] != current_sha

        def check_grid
          grid = @result["grid"] || {}
          types = grid.values.flat_map(&:keys).uniq
          table(class: "text-xs border-collapse", data: { check_grid: true }) do
            thead { tr { th(class: "px-2 text-left") { "" }; grid.each_key { |size| th(class: "px-2") { size } } } }
            tbody do
              types.each do |type|
                tr do
                  th(class: "px-2 text-left font-normal") { doc_type_label(type) }
                  grid.each_value { |cells| grid_cell(cells[type]) }
                end
              end
            end
          end
          messages("errors", "text-red-700")
          messages("warnings", "text-amber-700")
        end

        def grid_cell(cell)
          return td(class: "px-2 text-center text-slate-300") { "–" } unless cell

          mark = cell["errors"].any? ? "✗" : (cell["warnings"].any? ? "!" : "✓")
          td(class: "px-2 text-center", title: (cell["errors"] + cell["warnings"]).join("\n")) { "#{mark} #{cell['pages']}" }
        end

        def messages(key, css)
          list = Array(@result[key])
          return if list.empty?

          ul(class: "text-xs #{css} list-disc pl-5") { list.first(50).each { li { it } } }
        end

        def published_actions
          # ISO date: the host's locales needn't define date formats (ko has none).
          p(class: "text-sm text-slate-600") { t("published_on", date: @theme.published_at.to_date.iso8601) } if @theme.published_at
          div(class: "flex gap-3") do
            # Download and Copy arrive with Task 10's routes; until then the buttons are left out.
            routes = Design::Engine.routes.url_helpers
            a(href: helpers.theme_package_path(@theme)) { RubyUI::Button(variant: :primary) { t("download") } } if routes.respond_to?(:theme_package_path)
            post_button(helpers.theme_draft_copy_path(@theme), t("copy_to_draft")) if routes.respond_to?(:theme_draft_copy_path)
          end
        end

        def post_button(url, label)
          form(action: url, method: "post") do
            input(type: "hidden", name: "authenticity_token", value: helpers.form_authenticity_token)
            button(type: "submit", class: "rounded bg-slate-900 px-3 py-1.5 text-sm font-medium text-white disabled:opacity-50") { label }
          end
        end
      end
    end
  end
end
