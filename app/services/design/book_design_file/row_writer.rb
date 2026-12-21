module Design
  module BookDesignFile
    # A design's rows (Exporter#theme_attributes' shape, or DesignReader's) written onto a theme
    # that has none: its base styles, its one paper size at `page_size_mm`, the document designs
    # with their heading elements and styles, its table styles. Loader writes an imported design
    # with it; BookDesignFile.fill! a book's working copy (book_write, stage 2). images: the image
    # source (ref → a file's path) or {ref => bytes} for the pictures the designs name (spec
    # 2026-12-21 §5); nil when they name none. pictures: false attaches none and reads none.
    class RowWriter
      # Never applied from a file: ids, ownership, timestamps.
      SKIPPED = %w[id created_at updated_at theme_id paper_size_id document_design_id styleable_type styleable_id
                   user_id book_id source_theme_id imported_at source_file].freeze

      def initialize(theme, attributes, page_size_mm:, images: nil, pictures: true)
        @theme = theme
        @attributes = attributes
        @page_size_mm = page_size_mm
        @images = images
        @pictures = pictures
      end

      # The rows written; the paper size.
      def write!
        Array(@attributes["paragraph_styles"]).each { @theme.base_paragraph_styles.create!(row(Design::ParagraphStyle, it)) }
        paper_size = create_paper_size(@attributes.fetch("paper_size") { raise Error, "manifest.json: theme has no paper_size" })
        Array(@attributes["document_designs"]).each { create_document_design(paper_size, it) }
        table_rows(@attributes["table_styles"]).each { @theme.table_styles.create!(it) }
        paper_size
      end

      private

      # At the file's size (page_size_mm: design.yml's default_size, else the inner book's); the
      # file's override marks, not the ones an explicit creation
      # sets (PaperSize#capture_explicit_overrides marks every field given).
      def create_paper_size(source)
        width, height = @page_size_mm
        paper_size = @theme.paper_sizes.create!(row(Design::PaperSize, source).merge("width_mm" => width, "height_mm" => height))
        paper_size.update_column(:overridden_fields, source["overridden_fields"]) if source["overridden_fields"].is_a?(Array)
        paper_size
      end

      # Its rows replace what creating it generated (DefaultGenerator's scaled headings).
      def create_document_design(paper_size, source)
        design = paper_size.document_designs.create!(row(Design::DocumentDesign, source))
        styles = Array(source["paragraph_styles"])
        design.paragraph_styles.where.not(name: styles.map { it["name"] }).delete_all
        Array(source["heading_elements"]).each { design.heading_elements.create!(row(Design::HeadingElement, it)) }
        styles.each { design.upsert_paragraph_style!(it["name"], row(Design::ParagraphStyle, it).symbolize_keys) }
        attach_pictures(design, source) if @pictures
      end

      # Each picture the layout names, attached as a fresh blob of the image source's bytes: never a
      # blob another row has, so purging old rows never takes a picture still in use.
      def attach_pictures(design, source)
        Pictures::KEYS.each do |key|
          ref = source[key] or next
          next if design.public_send(key).attach(Pictures.attachable(ref, picture_bytes(ref)))

          raise Error, "#{design.doc_type}.#{key}: #{design.errors.full_messages.to_sentence}"
        end
      end

      # The picture's bytes, checked against its reference; Error with no source, a source that
      # raises, or wrong bytes. A package's source raises DesignCraftRb::BookDesign::Error, named
      # here; a draft's (Pictures.of) raises BookDesignFile::Error naming the reference already.
      def picture_bytes(ref)
        raise Error, "#{ref}: a picture with no image source" unless @images

        bytes = begin
          DesignCraftRb::BookDesign::Images.bytes_of(@images, ref)
        rescue DesignCraftRb::BookDesign::Error => e
          raise Error, "#{ref}: #{e.message}"
        end
        problem = DesignCraftRb::BookDesign::Images.problem(ref, bytes)
        raise Error, problem if problem

        bytes
      end

      # A document type's own table styles only where the host's table has the column.
      def table_rows(rows)
        Array(rows).reject { it["doc_type"].present? && !Design::TableStyle.typed? }.map { row(Design::TableStyle, it) }
      end

      # The source's fields the model has (a host may lack some), less ids and timestamps.
      def row(model, source)
        source.to_h.slice(*model.column_names).except(*SKIPPED)
      end
    end
  end
end
