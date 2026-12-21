# Configure Rails environment for the design engine's standalone test suite.
ENV["RAILS_ENV"] = "test"

require_relative "dummy/config/environment"

ActiveRecord::Migrator.migrations_paths = [ File.expand_path("dummy/db/migrate", __dir__) ]

# Build the schema into the (scratch) test DB. The dummy app has no migrations;
# its schema lives in test/dummy/db/schema.rb.
ActiveRecord::Schema.verbose = false
load File.expand_path("dummy/db/schema.rb", __dir__)

require "rails/test_help"

module ActiveSupport
  class TestCase
    # Engine fixtures (users.yml) live under test/fixtures.
    self.fixture_paths = [ File.expand_path("fixtures", __dir__) ]
    self.file_fixture_path = File.expand_path("fixtures/files", __dir__)
    fixtures :all

    # The suite runs in parallel and several tests flip Design.config
    # (authorize / authoring / authenticate). Snapshot + restore the whole
    # config around every test so mutations never leak across tests or workers.
    # CurrentDesigner (the signed-in user) is reset by Rails' CurrentAttributes
    # per-request/test, but we clear it defensively too.
    setup do
      @__design_config_snapshot = Design.config.dup
    end

    teardown do
      Design.instance_variable_set(:@config, @__design_config_snapshot)
      CurrentDesigner.reset
    end

    private

    # Sign in for the standalone engine: make Design.current_user resolve to the
    # given user WITHOUT any host session endpoint. Accepts a fixture name
    # (Symbol/String, e.g. :david) or a User record.
    #
    # Replaces the host's `sign_in :david`. The dummy app's authenticate proc
    # reads CurrentDesigner.user, so this also satisfies authenticate!.
    def sign_in(user)
      user = users(user) if user.is_a?(Symbol) || user.is_a?(String)
      CurrentDesigner.user = user
      user
    end

    # Explicit alias for the engine's vocabulary: sign in as someone who can
    # design. Defaults to the administrator fixture.
    def sign_in_designer(user = :david)
      sign_in(user)
    end

    def sign_out
      CurrentDesigner.user = nil
    end

    # Skips the test unless designcraft_rb and designcraft-cli are there: for the tests that lay out
    # with the engine.
    def designcraft_cli!
      require "designcraft_rb"
      DesignCraftRb::Client.find_cli
    rescue LoadError, DesignCraftRb::CliNotFound => e
      skip e.message
    end
  end
end

# book_write gives design_table_styles a nullable doc_type (a document type's own
# tables); the dummy schema, like book_design's, has none. Include this to add the
# column for a test: inside the test's transaction (SQLite DDL rolls back with it),
# with book_write's indexes in place of the (theme_id, name) one. The column
# information is reset after the rollback so later tests see the plain schema.
module TypedTableStyles
  def add_table_style_doc_type!
    connection = Design::TableStyle.connection
    connection.add_column :design_table_styles, :doc_type, :string
    connection.remove_index :design_table_styles, name: "index_design_table_styles_on_theme_id_and_name"
    connection.add_index :design_table_styles, [ :theme_id, :doc_type, :name ], unique: true
    connection.add_index :design_table_styles, [ :theme_id, :name ], unique: true,
                         where: "doc_type IS NULL", name: "index_design_table_styles_defaults"
    Design::TableStyle.reset_column_information
  end

  def after_teardown
    super
    Design::TableStyle.reset_column_information
  end
end

require "zlib"

# Pictures for the image tests (Images B): PNG bytes of a given pixel size, real (a solid colour)
# or only the header (enough for the format, the reference and DesignCraftRb::ImageSize; nothing
# decodes it), a JPEG header, and an SVG.
module TestPictures
  def png_bytes(width, height, header_only: false)
    chunk = ->(type, data) { [ data.bytesize ].pack("N") + type.b + data + [ Zlib.crc32(type.b + data) ].pack("N") }
    head = "\x89PNG\r\n\x1A\n".b + chunk.("IHDR", [ width, height, 8, 2, 0, 0, 0 ].pack("NNCCCCC"))
    return head if header_only

    rows = ("\x00".b + ("\xCC\x22\x22".b * width)) * height
    head + chunk.("IDAT", Zlib::Deflate.deflate(rows)) + chunk.("IEND", "".b)
  end

  def jpeg_header(width, height)
    "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00".b + "\xFF\xC0\x00\x11\x08".b +
      [ height, width ].pack("nn") + "\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01\xFF\xD9".b
  end

  def svg_bytes = %(<svg xmlns="http://www.w3.org/2000/svg" width="120" height="80"><rect width="120" height="80" fill="#c33"/></svg>).b

  # Attaches bytes as dd's picture `key` as the studio's upload does: no format check.
  def attach_picture!(dd, key, bytes, filename: "picture.bin")
    dd.public_send(key).attach(io: StringIO.new(bytes), filename: filename, content_type: "application/octet-stream")
    dd.public_send(key)
  end

  # A picture whose reference is cached (as fill! and the Loader attach them) but whose file is
  # gone from storage and from tmp/design_pictures: a storage cleanup, a DB copied without storage/.
  # Its reference.
  def missing_picture!(dd, key)
    blob = attach_picture!(dd, key, png_bytes(rand(300..900), 7)).blob
    ref = Design::BookDesignFile::Pictures.ref(blob)
    blob.service.delete(blob.key)
    FileUtils.rm_f(Design::BookDesignFile::Pictures.root.join(ref))
    ref
  end

  # A picture whose cached metadata names bytes it doesn't hold (a direct upload can set any). Its
  # (false) reference: a random one, or `as`'s bytes' reference.
  def lying_picture!(dd, key, as: nil)
    blob = attach_picture!(dd, key, png_bytes(rand(300..900), 9)).blob
    sha = as ? Digest::SHA256.hexdigest(as) : SecureRandom.hex(32)
    blob.update!(metadata: blob.metadata.merge("sha256" => sha, "image_format" => "png"))
    Design::BookDesignFile::Pictures.ref(blob)
  end
end

# The PDF a live preview lays out (generate deletes its work dir, so the bytes are taken at the
# rasterize step), opened with HexaPDF: for tests that look at what the engine drew.
module TestPreviewPdf
  def preview_pdf(dd, paper_size)
    require "hexapdf"
    service = Design::PreviewService.new(dd, paper_size: paper_size, live: true)
    pdf = nil
    service.define_singleton_method(:convert_pdf_to_jpgs) do |path, dir|
      pdf = File.binread(path)
      Design::PdfToJpg.convert_pages(path, dir, max_pages: 1, dpi: 72)
    end
    result = service.generate
    assert result[:success], "#{dd.doc_type}: #{result[:error]}"
    HexaPDF::Document.new(io: StringIO.new(pdf))
  end
end
