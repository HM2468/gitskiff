# == Schema Information
#
# Table name: ticket_field_values(Ticket custom field values)
#
#  id         :bigint(8)        not null, primary key
#  value_bool :boolean
#  value_dt   :datetime
#  value_int  :integer
#  value_ints :bigint(8)        default([]), is an Array
#  value_num  :decimal(, )
#  value_text :text
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  field_id   :integer          not null
#  ticket_id  :integer          not null
#
# Indexes
#
#  idx_fv_dt                 (field_id,value_dt)
#  idx_fv_field_bool_ticket  (field_id,value_bool,ticket_id)
#  idx_fv_field_dt_ticket    (field_id,value_dt,ticket_id)
#  idx_fv_field_int_ticket   (field_id,value_int,ticket_id)
#  idx_fv_field_num_ticket   (field_id,value_num,ticket_id)
#  idx_fv_int                (field_id,value_int)
#  idx_fv_ints               (value_ints) USING gin
#  idx_fv_num                (field_id,value_num)
#  idx_fv_ticket             (ticket_id)
#  idx_fv_unique             (ticket_id,field_id) UNIQUE
#
class TicketFieldValue < ActiveRecord::Base
  self.table_name = 'ticket_field_values'
  belongs_to :ticket
  belongs_to :ticket_field, foreign_key: :field_id
  alias_method :field, :ticket_field

  validates :ticket_id, uniqueness: { scope: :field_id }

  after_save :sync_search_document
  after_destroy :sync_search_document

  def typed_value
    case field.value_type
    when 'number'                    then value_num
    when 'date', 'datetime'          then value_dt
    when 'boolean'                   then value_bool
    when 'user', 'enum', 'relation'  then value_int
    when 'multi_enum'                then value_ints || []
    else                                  value_text
    end
  end

  def typed_value=(val)
    case field.value_type
    when 'number'                    then self.value_num  = val
    when 'date', 'datetime'          then self.value_dt   = val
    when 'boolean'                   then self.value_bool = val
    when 'user', 'enum', 'relation'  then self.value_int  = val
    when 'multi_enum'                then self.value_ints = normalize_int_array(val)
    else                                  self.value_text = val
    end
  end

  private

  def sync_search_document
    return unless ticket_field&.field_key.in?(Search::TicketIndexer::FIELD_KEYS)
    return if destroyed_by_association

    Search::TicketIndexer.call(ticket)
  end

  # Accepts comma-joined id strings ("1,3"), id arrays ([1, 3]) or
  # string id arrays (["1", "3"]); always stores an integer array.
  def normalize_int_array(val)
    items = val.is_a?(String) ? val.split(',') : Array(val)
    items.filter_map { |v| v.to_s.strip.presence&.to_i }
  end
end
