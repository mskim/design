module Design
  class ThemeCheck
    # Lays out each materialized size's samples (BookDesignFile::Exporter::DOC_TYPES: not the
    # cover panels, the document cover or a blank page), as the exporter does, but with
    # DesignCraft's preflight on: overset text, missing fonts and glyphs, figures with no room.
    # One designcraft-cli for the whole check.
    #
    #   Layout.new.call({ "152x225" => materializer, ... })
    #   # => { "152x225" => { "chapter" => { "pages" => 3, "errors" => [...], "warnings" => [...] } } }
    class Layout
      DOC_TYPES = BookDesignFile::Exporter::DOC_TYPES
      # Preflight kinds that say nothing about a design (the sample's colours are the design's).
      IGNORED = %w[rgbColor].freeze

      def call(materializers)
        require "designcraft_rb"
        Dir.mktmpdir("theme_check") do |work|
          DesignCraftRb::Client.open do |client|
            materializers.to_h { |size, m| [ size, lay_out_size(client, m, work) ] }
          end
        end
      end

      private

      def lay_out_size(client, materializer, work)
        designs = materializer.document_designs.select { DOC_TYPES.include?(it.doc_type) }
        designs.to_h { [ it.doc_type, lay_out(client, it, materializer.paper_size, work) ] }
      end

      def lay_out(client, design, paper_size, work)
        rows = BookDesignFile::Exporter::Sample.new(design, paper_size: paper_size, work_dir: work).rows
        document = rows.to_spec(base_dir: work).unit.to_document(font_dir: DesignCraftRb.font_dir, start_page: 1)
        issues = document.build(client, preflight: { ignore: IGNORED }).issues
        pages = client.tool(:inspect_document)["pageCount"].to_i
        { "pages" => pages, "errors" => issues.select(&:error?).map(&:to_s), "warnings" => issues.reject(&:error?).map(&:to_s) }
      rescue DesignCraftRb::Error => e
        { "pages" => 0, "errors" => [ e.message ], "warnings" => [] }
      ensure
        close(client)
      end

      def close(client)
        client.execute("file.close")
      rescue DesignCraftRb::Error
        nil # nothing was open
      end
    end
  end
end
