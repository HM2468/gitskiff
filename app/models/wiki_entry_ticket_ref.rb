# frozen_string_literal: true

# WikiEntryTicketRef — join between a WikiEntry and a Ticket.
# Replaces TicketDocNodeRef (doc_node_id -> entry_id).
class WikiEntryTicketRef < ActiveRecord::Base
  attr_accessor :updated_by

  belongs_to :ticket
  belongs_to :wiki_entry, foreign_key: :entry_id

  validates_uniqueness_of :ticket_id, scope: :entry_id

  after_create  -> { create_operate_log(:link) }
  after_destroy -> { create_operate_log(:unlink) }

  private

  def create_operate_log(type)
    create_params = {
      state_type:          TicketOperateLog::STATE_TYPE["#{type}_doc_node".to_sym],
      after_change:        wiki_entry,
      after_change_value:  wiki_entry.name,
      after_change_id:     wiki_entry.id,
      user_id:             updated_by&.id || ticket.updated_by&.id,
      through_type:        nil,
      through_id:          nil,
      through_value:       nil
    }
    if ticket.blank? || ticket.new_record?
      create_params[:target_id]   = ticket_id
      create_params[:target_type] = 'Ticket'
      OperateLog.create(create_params)
    else
      ticket.operate_logs.create(create_params)
    end
  end
end
