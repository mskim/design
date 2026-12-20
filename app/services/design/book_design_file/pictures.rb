require "designcraft_rb"

module Design
  module BookDesignFile
    # A draft's pictures (spec 2026-12-21 §5 "From a draft's rows"): each attached picture's
    # reference, images/<sha256>.<ext>, and the image source that maps a reference back to a file.
    # The SHA-256 and the format are cached in the blob's metadata ("sha256", "image_format"):
    # Active Storage's own checksum is MD5, and a blob's bytes never change. A file that is none of
    # the four formats is cached as "none". A picture that can't be named is Unreadable.
    #
    #   Pictures.refs(designs)               # => { dd => { "page_bg_image" => "images/9f…08.png" } }
    #   Pictures.of(theme).call("images/9f…08.png") # => ".../tmp/design_pictures/images/9f…08.png"
    module Pictures
      Images = DesignCraftRb::BookDesign::Images

      # The attachments design.yml names, in the order the writer writes them.
      KEYS = Images::REFERENCE_KEYS
      CONTENT_TYPES = { "jpg" => "image/jpeg", "png" => "image/png", "svg" => "image/svg+xml", "pdf" => "application/pdf" }.freeze
      # The studio's file inputs: the four formats.
      ACCEPT = (CONTENT_TYPES.values + %w[.jpg .jpeg .png .svg .pdf]).join(",").freeze
      # metadata["image_format"] of a file that is none of the four.
      NONE = "none"

      # Pictures design.yml can't name: problems, [[doc_type, key, reason]], the reason
      # "unreadable" (none of the four formats) or "missing" (its file is gone).
      class Unreadable < DesignWriter::Unwritable
        attr_reader :problems

        def initialize(problems)
          @problems = problems
          super(problems.map { |type, key, reason| "#{type}.#{key}: #{reason == 'missing' ? 'its file is missing' : 'not a JPEG, PNG, SVG or PDF'}" }.join("; "))
        end
      end

      module_function

      # The blob's reference, from its cached metadata, else from its bytes (then cached).
      # Images::UnknownFormat, or ActiveStorage::FileNotFoundError, when it can't be named.
      def ref(blob)
        sha, format = blob.metadata.values_at("sha256", "image_format")
        raise Images::UnknownFormat, "not a JPEG, PNG, SVG or PDF" if format == NONE
        return "#{Images::DIR}/#{sha}.#{format}" if sha && format

        bytes = blob.download
        blob.update!(metadata: blob.metadata.merge("sha256" => Digest::SHA256.hexdigest(bytes), "image_format" => Images.format(bytes) || NONE))
        ref(blob)
      end

      # A file holding the picture, named by its reference under tmp/design_pictures (the engine
      # and Package.write read pictures from files): copied once, through a part file renamed into
      # place, from any storage service.
      def path(blob)
        target = root.join(ref(blob))
        return target.to_s if target.file?

        FileUtils.mkdir_p(target.dirname)
        part = target.dirname.join("#{target.basename}.#{SecureRandom.hex(6)}.part")
        File.open(part, "wb") { |file| blob.download { file.write(it) } }
        File.rename(part, target)
        target.to_s
      ensure
        FileUtils.rm_f(part) if part
      end

      def root = Rails.root.join("tmp", "design_pictures")

      # { dd => { key => ref } } for the designs' attached pictures, in KEYS order. Unreadable
      # names every picture that can't be named.
      def refs(designs)
        problems = []
        found = designs.to_h do |dd|
          refs = KEYS.each_with_object({}) do |key, out|
            picture = dd.public_send(key)
            next unless picture.attached?

            out[key] = ref(picture.blob)
          rescue Images::UnknownFormat
            problems << [ dd.doc_type, key, "unreadable" ]
          rescue ActiveStorage::FileNotFoundError
            problems << [ dd.doc_type, key, "missing" ]
          end
          [ dd, refs ]
        end
        raise Unreadable, problems if problems.any?

        found
      end

      # The image source over the designs' pictures (spec §5): a reference → its file. A reference
      # the designs don't have raises BookDesignFile::Error.
      def source(designs)
        blobs = refs(designs).each_with_object({}) do |(dd, found), out|
          found.each { |key, ref| out[ref] ||= dd.public_send(key).blob }
        end
        ->(ref) { (blob = blobs[ref]) ? path(blob) : raise(Error, "#{ref}: no such picture in the design") }
      end

      # The draft's image source: its default size's designs, the rows design.yml is written from.
      # A picture's bytes to attach as the reference `ref` names them (RowWriter): content type and
      # metadata from the reference, the bytes in memory (Active Storage uploads after commit, when
      # a package's unpacked files may be gone), never identified again.
      def attachable(ref, bytes)
        format = File.extname(ref).delete_prefix(".")
        { io: StringIO.new(bytes), filename: File.basename(ref), content_type: CONTENT_TYPES.fetch(format), identify: false,
          metadata: { "sha256" => File.basename(ref, ".*"), "image_format" => format } }
      end

      def of(theme) = source(theme.default_paper_size ? designs_of(theme.default_paper_size) : [])

      # A paper size's designs with their pictures loaded.
      def designs_of(paper_size)
        paper_size.document_designs.order(:id).includes(heading_bg_image_attachment: :blob, page_bg_image_attachment: :blob).to_a
      end
    end
  end
end
