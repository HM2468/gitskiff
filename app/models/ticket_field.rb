# == Schema Information
#
# Table name: ticket_fields
#
#  id          :bigint(8)        not null, primary key
#  description :string(191)
#  field_type  :string(32)       not null
#  name        :string(64)       not null
#  options     :text
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  team_id     :integer          not null
#
# Indexes
#
#  idx_tf_team_id    (team_id)
#  idx_tf_team_name  (team_id,name) UNIQUE
#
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
