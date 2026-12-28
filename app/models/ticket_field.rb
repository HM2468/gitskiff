# == Schema Information
#
# Table name: ticket_fields
#
#  id                  :integer          not null, primary key
#  default_value       :string
#  display_width       :integer          default(120)
#  field_key           :string(64)
#  is_hidden           :boolean          default(FALSE)
#  is_required         :boolean          default(FALSE)
#  is_system           :boolean          default(FALSE)
#  name                :string
#  name_i18n_key       :string(128)
#  options             :text
#  placeholder         :string
#  searchable          :boolean          default(FALSE), not null
#  sort                :integer          default(0)
#  sortable            :boolean          default(FALSE), not null
#  value_type          :string(32)       default("text"), not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  ticket_field_set_id :bigint(8)        not null
#
# Indexes
#
#  idx_fields_field_set      (ticket_field_set_id)
#  idx_fields_key_field_set  (field_key,ticket_field_set_id)
#  idx_fields_set_key        (ticket_field_set_id,field_key) UNIQUE WHERE (field_key IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_field_set_id => ticket_types.id)
#
class TicketField < ActiveRecord::Base
  self.table_name = 'ticket_fields'

  VALUE_TYPES = %w[text textarea number date datetime boolean user enum multi_enum url relation].freeze

  # prefix: true avoids the class method "enum" clashing with the ActiveRecord
  # enum macro itself (predicate methods become e.g. #value_type_enum?).
  enum :value_type, VALUE_TYPES.index_by(&:itself),
       prefix: true, default: :text, validate: true

  belongs_to :ticket_type, foreign_key: :ticket_field_set_id
  has_many :ticket_field_values, foreign_key: :field_id, dependent: :destroy, inverse_of: :ticket_field

  validates :field_key, uniqueness: { scope: :ticket_field_set_id }, allow_nil: true
  validates :name, presence: true, if: -> { !is_system? }

  before_update :protect_system_fields

  scope :for_field_set, ->(field_set_id) {
    where(ticket_field_set_id: field_set_id).order(:sort, :id)
  }

  scope :by_key, ->(key, field_set_ids:) {
    where(field_key: key, ticket_field_set_id: field_set_ids)
  }

  def display_name(locale = I18n.locale)
    return name if name.present?
    is_system? && name_i18n_key.present? ? I18n.t(name_i18n_key, locale:) : name
  end

  # Key of the field in API field_values maps: the stable field_key of system
  # fields, "field_<id>" for custom fields (which have no field_key)
  def api_key
    field_key || "field_#{id}"
  end

  def option_field?
    %w[enum multi_enum].include?(value_type)
  end

  # The field-backed title / description pair stamped on every ticket type;
  # managed automatically, never editable through the type settings dialogs.
  def core_field?
    [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ].include?(field_key)
  end

  def member_field?
    value_type == 'user'
  end

  private

  # Storage identity of system fields (key / type / set) must stay stable so
  # existing field values keep resolving; everything else is editable.
  def protect_system_fields
    return unless is_system?
    if (changed & %w[field_key value_type name_i18n_key is_system ticket_field_set_id]).any?
      errors.add(:base, I18n.t('teams.settings.ticket_type.system_field_immutable'))
      throw :abort
    end
  end
end
