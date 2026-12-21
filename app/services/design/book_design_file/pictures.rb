require "designcraft_rb"

module Design
  module BookDesignFile
    # A draft's pictures (spec 2026-12-21 §5 "From a draft's rows"): each attached picture's
    # reference, images/<sha256>.<ext>, and the image source that maps a reference back to a file.
    # The SHA-256 and the format are cached in the blob's metadata ("sha256", "image_format"):
    # Active Storage's own checksum is MD5, and a blob's bytes never change. A file that is none of
    # the four formats caches "none" with the formats it was read against ("image_formats_checked"):
    # trusted while the engine takes the same formats, read again once it takes others.
    # A picture that can't be named is Unreadable. The cache is never trusted with the shared file:
    # a direct upload can set any metadata, so path checks the bytes against the name it copies to,
    # and a file already copied against the blob's MD5 checksum (Active Storage verifies it on upload).
    # "Picture" here is the spec's "image"; `images:` (Pictures.source, Pictures.of) is its image source.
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
      # The formats a cached "none" was read against: the engine's, now.
      FORMATS_CHECKED = Images::FORMATS.join(",").freeze
      # Pictures design.yml can't name: problems, [[doc_type, key, reason]], the reason
      # "unreadable" (none of the four formats) or "missing" (its file is gone).
      class Unreadable < DesignWriter::Unwritable
        attr_reader :problems

        def initialize(problems)
          @problems = problems
          super(problems.map { |type, key, reason| "#{type}.#{key}: #{reason == 'missing' ? 'its file is missing' : 'not a JPEG, PNG, SVG or PDF'}" }.join("; "))
        end
      end

      # A picture the image source can't give a file for: its reference, the reason ("missing":
      # its file is gone; "unreadable": its bytes are not the ones the reference says) and its
      # owners, [[doc_type, key]] of the pictures that carry the reference. Check and Publish
      # localize it (once, whatever the size), naming the designs that hold it.
      class Broken < Error
        attr_reader :ref, :reason, :owners

        def initialize(message, ref:, reason:, owners: [])
          @ref = ref
          @reason = reason
          @owners = owners
          super(message)
        end
      end

      module_function

      # The blob's reference, from its cached metadata (when it is a reference at all), else from
      # its bytes (then cached). Images::UnknownFormat, or ActiveStorage::FileNotFoundError, when
      # it can't be named.
      def ref(blob)
        metadata = blob.metadata
        cached = "#{Images::DIR}/#{metadata['sha256']}.#{metadata['image_format']}"
        return cached if Images.reference?(cached)
        raise Images::UnknownFormat, "not a JPEG, PNG, SVG or PDF" if known_unreadable?(metadata)

        sha, format = read(blob)
        unless format
          blob.update!(metadata: metadata.except("sha256").merge("image_format" => "none", "image_formats_checked" => FORMATS_CHECKED))
          raise Images::UnknownFormat, "not a JPEG, PNG, SVG or PDF"
        end
        blob.update!(metadata: metadata.except("image_formats_checked").merge("sha256" => sha, "image_format" => format))
        "#{Images::DIR}/#{sha}.#{format}"
      end

      # Bytes read as none of the formats the engine takes now.
      def known_unreadable?(metadata) = metadata["image_format"] == "none" && metadata["image_formats_checked"] == FORMATS_CHECKED

      # A file holding the picture, named by its reference (`name`, the blob's by default) under
      # tmp/design_pictures (the engine and Package.write read pictures from files): copied once,
      # through a part file renamed into place, from any storage service. Bytes that are not the
      # ones the name says (a blob whose metadata lies) never take the name: the cache is dropped,
      # and Images::UnknownFormat. A file already copied is the blob's only if its MD5 is the
      # blob's checksum; else the blob is copied (and checked) again. ActiveStorage::FileNotFoundError
      # when the blob's file is gone.
      def path(blob, name = ref(blob))
        target = root.join(name)
        return target.to_s if target.file? && blob.checksum == Digest::MD5.file(target).base64digest

        FileUtils.mkdir_p(target.dirname)
        part = target.dirname.join("#{target.basename}.#{SecureRandom.hex(6)}.part")
        sha, format = File.open(part, "wb") { |file| read(blob, into: file) }
        unless "#{Images::DIR}/#{sha}.#{format}" == name
          blob.update!(metadata: blob.metadata.except("sha256", "image_format", "image_formats_checked"))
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
      # names every picture that can't be named; given `problems`, they are added to it instead,
      # and the pictures that can be named are still returned.
      def refs(designs, problems: nil)
        collect = problems
        problems ||= []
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
        raise Unreadable, problems if problems.any? && !collect

        found
      end

      # Why the picture can't be given a file for `ref` ("missing" or "unreadable"), or nil.
      def fault(blob, ref)
        path(blob, ref)
        nil
      rescue ActiveStorage::FileNotFoundError
        "missing"
      rescue Images::UnknownFormat
        "unreadable"
      end

      # The image source over the designs' pictures (spec §5): a reference → its file. Every
      # failure is a BookDesignFile::Error naming the reference: a plain Error for one the designs
      # don't have; a Broken for a picture whose file is gone, or one whose bytes are not the ones
      # the reference says (its cached reference is trusted until here, so these surface when the
      # file is first copied).
      # The file is always checked against the reference asked for: a lying blob, its cache
      # dropped by path, is never answered later with its real picture's file. A file given once
      # is given again without another check (a source lives for one Check or one Publish).
      def source(designs)
        blobs = {}
        owners = {}
        refs(designs).each do |dd, found|
          found.each do |key, ref|
            blobs[ref] ||= dd.public_send(key).blob
            (owners[ref] ||= []) << [ dd.doc_type, key ]
          end
        end
        given = {}
        lambda do |ref|
          blob = blobs[ref] or raise Error, "#{ref}: no such picture in the design"
          given[ref] ||= path(blob, ref)
        rescue ActiveStorage::FileNotFoundError
          raise Broken.new("#{ref}: its file is missing", ref: ref, reason: "missing", owners: owners.fetch(ref, []))
        rescue Images::UnknownFormat => e # path's message names the reference
          raise Broken.new(e.message, ref: ref, reason: "unreadable", owners: owners.fetch(ref, []))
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

      # Gives `to` (a copy of `from`, saved) each of `from`'s pictures, sharing the blob: dup skips
      # attachments, and Active Storage keeps a blob while any attachment uses it, so `from` can
      # still be destroyed. ActiveRecord::RecordInvalid when `to` can't take one.
      def share!(from, to)
        KEYS.each do |key|
          picture = from.public_send(key)
          next unless picture.attached?

          to.public_send(key).attach(picture.blob) or raise ActiveRecord::RecordInvalid, to
        end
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
