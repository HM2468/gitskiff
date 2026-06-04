class TicketField < ActiveRecord::Base
  FIELD_TYPES = %w[
    single_line multiline_text int_input date_select
    mono_select multi_select radio checkbox float_input member
  ].freeze

  OPTION_FIELDS       = %w[mono_select multi_select radio checkbox].freeze

  belongs_to :team
  has_many :field_category_refs, dependent: :destroy
  has_many :ticket_categories, through: :field_category_refs
  has_many :field_values, dependent: :delete_all

  serialize :options, coder: JSON, type: Array

  validates :name, presence: true, length: { maximum: 64 },
            uniqueness: { scope: :team_id }
  validates :field_type, inclusion: { in: FIELD_TYPES }
end
