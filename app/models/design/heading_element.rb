module Design
  class HeadingElement < Design::ApplicationRecord
    self.table_name = "design_heading_elements"

    belongs_to :document_design, class_name: "Design::DocumentDesign"

    validates :element_type, :style_name, presence: true

    # The types the C2 dropdown offers: a hint only, not a validation (an imported element keeps its type).
    ELEMENT_TYPES = %w[title subtitle author publisher quote].freeze

    scope :in_order, -> { order(:position) }
  end
end
