module Design
  class Theme < Design::ApplicationRecord
    self.table_name = "design_themes"

    # user_class is read once at class-load time (the initializer must run first,
    # which it does — config/initializers run before models autoload). A host
    # cannot reconfigure the association class at runtime.
    belongs_to :user, class_name: Design.config.user_class, optional: true
    has_many :paper_sizes, class_name: "Design::PaperSize", dependent: :destroy
    has_many :document_designs, through: :paper_sizes
    has_many :base_paragraph_styles, as: :styleable, class_name: "Design::ParagraphStyle", dependent: :destroy
    has_many :table_styles, class_name: "Design::TableStyle", dependent: :destroy

    after_create :seed_default_styles

    validates :name, presence: true
    validates :locale, presence: true, inclusion: { in: %w[ko en ja zh] }

    # One style exists once per language (and per owner, and per book): a Korean
    # and an English "Classic" sit side by side, and every book's design keeps its
    # starter's name. For system themes this validation is the only guard —
    # SQLite's unique index treats NULL user_ids / book_ids as distinct.
    validates :name, uniqueness: { scope: %i[user_id locale book_id] }

    # The style every new book defaults to.
    DEFAULT_STYLE = "classic"

    # Spec 2026-12-19 §9: rules (styles + size rules, studio-authored) or template (pages).
    KINDS = %w[rules template].freeze
    # Spec §6: a draft is edited; a published design is final (D2).
    STATES = %w[draft published].freeze
    # book_write's Book#book_type values and the size a draft for them starts at (spec §3).
    BOOK_TYPE_SIZES = {
      "novel" => "152x225", "essay" => "152x225", "autobiography" => "152x225", "poem" => "152x225",
      "manual" => "152x225", "basic" => "152x225", "quiz_book_math" => "210x297", "picture_book" => "297x210"
    }.freeze

    validates :kind, inclusion: { in: KINDS }
    validates :state, inclusion: { in: STATES }
    # The table style a book's tables take unless the book or the table picks one (stage 2a
    # Task 9b). Only where the host has the column (book_write migrates it after book_design).
    validates :default_table_style, inclusion: { in: Design::TableStyle::ALLOWED_NAMES },
                                    if: -> { self.class.default_table_style_column? }
    # Only when they change, so an unrelated save never fails on them (or loads designcraft_rb).
    validate :book_types_fit, if: :book_types_changed?
    validate :published_is_final, on: :update

    AVAILABLE_FONTS = [
      "smShinShinMyungjoP-30", "smShinShinMyungjo", "Shinmoon", # Korean gothic: Noto Sans KR (no smGothic)
      "Minsoo-Regular", "Minsoo-Bold", # 민수, a Myungjo for body text (book_fonts, 2026-12-22)
      "NotoSerifKR-ExtraLight", "NotoSerifKR-Light", "NotoSerifKR-Regular", "NotoSerifKR-Medium",
      "NotoSerifKR-SemiBold", "NotoSerifKR-Bold", "NotoSerifKR-ExtraBold", "NotoSerifKR-Black",
      "NotoSansKR-Thin", "NotoSansKR-ExtraLight", "NotoSansKR-Light", "NotoSansKR-Regular",
      "NotoSansKR-Medium", "NotoSansKR-SemiBold", "NotoSansKR-Bold", "NotoSansKR-ExtraBold", "NotoSansKR-Black",
      "TimesNewRoman", "Georgia-Bold",
      "HiraMinProN-W3", "HiraMinProN-W6",
      "STSong", "STHeiti",
      "HakgyoansimGaeulsopungB", "HakgyoansimGaeulsopungL"
    ].freeze

    # Themes a book can start from (system and custom), i.e. everything but book designs.
    scope :starter_themes, -> { where(book_id: nil) }
    scope :system_themes, -> { starter_themes.where(user_id: nil) }
    scope :custom_themes, -> { starter_themes.where.not(user_id: nil) }

    # A book's own copy of a starter theme (the host's per-book design); never edited here.
    def book_design? = book_id.present?

    def system? = user_id.nil? && !book_design?

    def draft? = state == "draft"

    def published? = state == "published"

    # The publishing panel's runs (check_result: "status" queued/checking while Check runs,
    # "publishing" while Publish does; both with "queued_at"). One queued longer ago than this is
    # taken as stuck, its job gone: the page stops reloading itself and Publish is offered again.
    # (Check is always offered: it replaces check_result, so it also clears a stuck publish.)
    RUN_STALE_AFTER = 15.minutes
    # check_result statuses while Check runs (fresh or stale).
    RUNNING_STATUSES = %w[queued checking].freeze

    def check_running? = RUNNING_STATUSES.include?(check_result&.dig("status")) && run_fresh?

    def publish_running? = check_result&.dig("publishing").present? && run_fresh?

    def run_fresh?
      queued_at = Time.iso8601(check_result&.dig("queued_at").to_s)
      queued_at > RUN_STALE_AFTER.ago
    rescue ArgumentError
      false
    end

    # The published file (Publish writes it; Download serves it).
    def published_path = File.join(Design.published_dir, "#{file_basename}.book_design")

    # The default size's key ("152x225"), or nil without a paper size.
    def size_key
      ps = default_paper_size or return
      require "designcraft_rb"
      DesignCraftRb::BookDesign::HouseRules.size_key(ps.width_mm, ps.height_mm)
    end

    # The sizes the studio offers (spec 2026-12-19 §3.2), the default first; [] without a paper
    # size. Resolver.offered_sizes reads only the design's kind, default size and size_overrides,
    # so it is given exactly those (the rail renders on every page; writing the whole design.yml
    # for it would cost a DesignWriter run each time). A size_overrides the file would refuse
    # offers the default size only (Check reports the problem).
    def offered_size_keys
      key = size_key or return []
      design = DesignCraftRb::BookDesign::DesignFile.new(
        "kind" => kind, "default_size" => key, "size_overrides" => size_overrides.presence || {})
      DesignCraftRb::BookDesign::Resolver.offered_sizes(design)
    rescue DesignCraftRb::BookDesign::DesignFile::Invalid
      [ key ]
    end

    # The book types whose suggested size has another orientation than the default size's (a
    # design is one kind of page, spec §3); [] without a size. The validation runs only when the
    # book types change, so Check reports these too: a size can change under them.
    def book_type_misfits
      key = (size_key if persisted?) or return []
      (Array(book_types) & BOOK_TYPE_SIZES.keys).reject do |type|
        DesignCraftRb::BookDesign::HouseRules.same_orientation?(BOOK_TYPE_SIZES[type], key)
      end
    end

    # Where this theme's .db is exported: system themes at the root, custom themes
    # under their owner, book designs under their book.
    def export_dir
      base = Design.themes_dir
      return File.join(base, "book_#{book_id}") if book_design?
      system? ? base : File.join(base, "user_#{user_id}")
    end

    def db_path = File.join(export_dir, "#{file_basename}.db")

    def imported?
      imported_at.present?
    end

    # Single source of truth for "can this user edit this theme", shared by the
    # design UI (which chips/links to render) and the controllers' before_action.
    # Only designers edit themes ("users just use themes"). Custom themes are
    # shared across the one house's designers; system (baseline) themes are
    # always read-only — customize by cloning into a custom theme instead.
    # Book designs belong to the host's book and are never edited in the studio.
    def editable_by?(user)
      return false if book_design? || published?
      system? ? Design.authoring? : Design.authorize(user)
    end

    def default_paper_size
      paper_sizes.order(:id).first
    end

    # The size a theme from before one-size designs keeps (PaperSize.kept_of):
    # 신국판 when it has one, else its first.
    def primary_paper_size = Design::PaperSize.kept_of(paper_sizes)

    # The theme's file name without extension, used for every .db and
    # .book_design file: the style plus the language ("classic-ko"). A name that
    # parameterizes to nothing (all Korean, say) falls back to the id. A name
    # mixing ASCII with other letters carries the id too ("classic-12-ko"):
    # parameterize drops the Hangul, so "Classic 사륙판" would otherwise share
    # Classic's file and its .db would overwrite Classic's.
    def file_basename
      slug = name.to_s.parameterize
      return "#{slug.presence || "theme-#{id}"}-#{locale}" if slug.empty? || name.to_s.ascii_only?
      "#{slug}-#{id}-#{locale}"
    end

    # Whether the host has the default_table_style column: book_write migrates it after
    # book_design (stage 2a Part B). column_names is Active Record's memo, cleared by
    # reset_column_information, so a column migrated at runtime is seen.
    def self.default_table_style_column? = column_names.include?("default_table_style")

    # Theme column names `fields`, less default_table_style where the host has no column for it.
    def self.stored_fields(fields) = default_table_style_column? ? fields : fields - %w[default_table_style]

    # The default theme: the system Classic in `locale`, else the Korean one.
    # Books have no language yet, so callers pass nothing and get Korean.
    def self.default_for(locale = "ko")
      classic_in(locale) || classic_in("ko")
    end

    def self.classic_in(locale)
      system_themes.where(locale: locale.to_s).order(:id).detect { |t| t.name.to_s.parameterize == DEFAULT_STYLE }
    end
    private_class_method :classic_in

    private

    def seed_default_styles
      Design::ThemeStyleSeeder.call(self)
    end

    # Every book type is book_write's, and its suggested size has the design's orientation (a
    # design is one kind of page, spec §3).
    def book_types_fit
      types = Array(book_types)
      unknown = types - BOOK_TYPE_SIZES.keys
      errors.add(:book_types, I18n.t("design.publishing.unknown_book_types", types: unknown.join(", "))) if unknown.any?
      misfit = book_type_misfits
      errors.add(:book_types, I18n.t("design.publishing.book_types_misfit", types: misfit.join(", "), size: size_key)) if misfit.any?
    end

    # D2: once published, nothing changes (Publish itself moves a draft to published).
    def published_is_final
      return unless state_was == "published" && (changed - %w[updated_at]).any?

      errors.add(:base, I18n.t("design.publishing.final"))
    end
  end
end
