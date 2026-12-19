module Design
  class ThemeCheck
    # Lays out each materialized size's samples (BookDesignFile::Exporter::DOC_TYPES: not the
    # cover panels, the document cover or a blank page), as the exporter does, but with
    # DesignCraft's preflight on: overset text, missing fonts and glyphs, figures with no room.
    # One designcraft-cli for the whole check. font_dir: the book fonts (Check's font folder).
    #
    #   Layout.new.call({ "152x225" => materializer, ... }, font_dir: dir)
    #   # => { "152x225" => { "chapter" => { "pages" => 3, "errors" => [...], "warnings" => [...] } } }
    class Layout
      DOC_TYPES = BookDesignFile::Exporter::DOC_TYPES
      # Preflight kinds that say nothing about a design (the sample's colours are the design's).
      IGNORED = %w[rgbColor].freeze
      # A font the layout falls back from: a warning whatever the engine's severity (spec §5.3).
      WARNING_KINDS = %w[missingFont missingFontStyle].freeze

      def call(materializers, font_dir: DesignCraftRb.font_dir)
        require "designcraft_rb"
        Dir.mktmpdir("theme_check") do |work|
          DesignCraftRb::Client.open do |client|
            materializers.to_h { |size, m| [ size, lay_out_size(client, m, work, font_dir) ] }
          end
        end
      end

      private

      def lay_out_size(client, materializer, work, font_dir)
        designs = materializer.document_designs.select { DOC_TYPES.include?(it.doc_type) }
        designs.to_h { [ it.doc_type, lay_out(client, it, materializer.paper_size, work, font_dir) ] }
      end

      # An engine that timed out or exited stops the whole check (ThemeCheckJob records the
      # failure): every later cell would fail the same way. Any other engine error is this cell's.
      # An exception that is no DesignCraftRb::Error aborts the check too, and the job records it.
      def lay_out(client, design, paper_size, work, font_dir)
        rows = BookDesignFile::Exporter::Sample.new(design, paper_size: paper_size, work_dir: work).rows
        document = rows.to_spec(base_dir: work).unit.to_document(font_dir: font_dir, start_page: 1)
        issues = document.build(client, preflight: { ignore: IGNORED }).issues
        pages = client.tool(:inspect_document)["pageCount"].to_i
        { "pages" => pages, **sorted(issues) }
      rescue DesignCraftRb::Timeout, DesignCraftRb::ProcessExited
        raise
      rescue DesignCraftRb::Error => e
        { "pages" => 0, "errors" => [ e.message ], "warnings" => [] }
      ensure
        close(client)
      end

      # Preflight issues as {"errors", "warnings"} messages, "(page n)" as Issue#to_s numbers it.
      def sorted(issues)
        errors, warnings = issues.partition { it.error? && !WARNING_KINDS.include?(it.kind) }
        { "errors" => errors.map { message(it) }, "warnings" => warnings.map { message(it) } }
      end

      def message(issue) = "#{issue.message}#{" (page #{issue.page + 1})" if issue.page}"

      # Never masks the exception on its way out: nothing was open, or the engine is gone.
      def close(client)
        client.execute("file.close")
      rescue DesignCraftRb::Error, IOError, SystemCallError
        nil
      end
    end
  end
end
