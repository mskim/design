require "designcraft_rb"

module Design
  module BookDesignFile
    # A draft's pictures (spec 2026-12-21 §5 "From a draft's rows"): each attached picture's
    # reference, images/<sha256>.<ext>, and the image source that maps a reference back to a file.
    # The SHA-256 and the format are cached in the blob's metadata ("sha256", "image_format"):
    # Active Storage's own checksum is MD5, and a blob's bytes never change. A file that is none of
    # the four formats caches nothing (a later engine may take more), so it is read on each call.
    # A picture that can't be named is Unreadable. The cache is never trusted with the shared file:
    # a direct upload can set any metadata, so path checks the bytes against the name it copies to.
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
      # Pictures design.yml can't name: problems, [[doc_type, key, reason]], the reason
      # "unreadable" (none of the four formats) or "missing" (its file is gone).
      class Unreadable < DesignWriter::Unwritable
        attr_reader :problems

        def initialize(problems)
          @problems = problems
          super(problems.map { |type, key, reason| "#{type}.#{key}: #{reason == 'missing' ? 'its file is missing' : 'not a JPEG, PNG, SVG or PDF'}" }.join("; "))
        end
      end

      # A picture the image source can't give a file for: its reference and the reason ("missing":
      # its file is gone; "unreadable": its bytes are not the ones the reference says). Check
      # localizes it (once, whatever the size) and names the design that holds it.
      class Broken < Error
        attr_reader :ref, :reason

        def initialize(message, ref:, reason:)
          @ref = ref
          @reason = reason
          super(message)
        end
      end

      module_function

      # The blob's reference, from its cached metadata (when it is a reference at all), else from
      # its bytes (then cached). Images::UnknownFormat, or ActiveStorage::FileNotFoundError, when
      # it can't be named.
      def ref(blob)
        cached = "#{Images::DIR}/#{blob.metadata['sha256']}.#{blob.metadata['image_format']}"
        return cached if Images.reference?(cached)

        sha, format = read(blob)
        format or raise Images::UnknownFormat, "not a JPEG, PNG, SVG or PDF"
        blob.update!(metadata: blob.metadata.merge("sha256" => sha, "image_format" => format))
        "#{Images::DIR}/#{sha}.#{format}"
      end

      # A file holding the picture, named by its reference (`name`, the blob's by default) under
      # tmp/design_pictures (the engine and Package.write read pictures from files): copied once,
      # through a part file renamed into place, from any storage service. Bytes that are not the
      # ones the name says (a blob whose metadata lies) never take the name: the cache is dropped,
      # and Images::UnknownFormat. ActiveStorage::FileNotFoundError when the blob's file is gone.
      def path(blob, name = ref(blob))
        target = root.join(name)
        return target.to_s if target.file?

        FileUtils.mkdir_p(target.dirname)
        part = target.dirname.join("#{target.basename}.#{SecureRandom.hex(6)}.part")
        sha, format = File.open(part, "wb") { |file| read(blob, into: file) }
        unless "#{Images::DIR}/#{sha}.#{format}" == name
          blob.update!(metadata: blob.metadata.except("sha256", "image_format"))
          raise Images::UnknownFormat, "#{name}: the picture's bytes are not the ones its name says"
        end
        File.rename(part, target)
        target.to_s
      ensure
        FileUtils.rm_f(part) if part
      end

      # [sha256, format or nil] of the blob's bytes as they stream (copied to `into` too): only the
      # head the format sniff looks at is kept, never the whole file.
      def read(blob, into: nil)
        digest = Digest::SHA256.new
        head = +"".b
        blob.download do |chunk|
          digest << chunk
          head << chunk.b.byteslice(0, Images::SVG_SNIFF - head.bytesize) if head.bytesize < Images::SVG_SNIFF
          into&.write(chunk)
        end
        [ digest.hexdigest, Images.format(head) ]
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

      # The image source over the designs' pictures (spec §5): a reference → its file. Every
      # failure is a BookDesignFile::Error (a Broken, but for an unknown reference) naming the reference: one the designs don't have, a
      # picture whose file is gone, or one whose bytes are not the ones the reference says (its
      # cached reference is trusted until here, so these surface when the file is first copied).
      # The file is always checked against the reference asked for: a lying blob, its cache
      # dropped by path, is never answered later with its real picture's file.
      def source(designs)
        blobs = refs(designs).each_with_object({}) do |(dd, found), out|
          found.each { |key, ref| out[ref] ||= dd.public_send(key).blob }
        end
        lambda do |ref|
          blob = blobs[ref] or raise Error, "#{ref}: no such picture in the design"
          path(blob, ref)
        rescue ActiveStorage::FileNotFoundError
          raise Broken.new("#{ref}: its file is missing", ref: ref, reason: "missing")
        rescue Images::UnknownFormat => e
          raise Broken.new(e.message, ref: ref, reason: "unreadable") # path's message names the reference
        end
      end

      # A picture's bytes to attach as the reference `ref` names them (RowWriter): content type and
      # metadata from the reference, the bytes in memory (Active Storage uploads after commit, when
      # a package's unpacked files may be gone), never identified again.
      def attachable(ref, bytes)
        format = File.extname(ref).delete_prefix(".")
        { io: StringIO.new(bytes), filename: File.basename(ref), content_type: CONTENT_TYPES.fetch(format), identify: false,
          metadata: { "sha256" => File.basename(ref, ".*"), "image_format" => format } }
      end

      # The draft's image source: its default size's designs, the rows design.yml is written from.
      def of(theme) = source(theme.default_paper_size ? designs_of(theme.default_paper_size) : [])

      # A paper size's designs with their pictures loaded.
      def designs_of(paper_size)
        paper_size.document_designs.order(:id).includes(heading_bg_image_attachment: :blob, page_bg_image_attachment: :blob).to_a
      end
    end
  end
end
