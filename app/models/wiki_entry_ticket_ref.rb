# frozen_string_literal: true

# WikiEntryTicketRef — join between a WikiEntry and a Ticket.
# Replaces TicketDocNodeRef (doc_node_id -> entry_id).
# == Schema Information
#
# Table name: wiki_entry_ticket_refs
#
#  id                           :bigint(8)        not null, primary key
#  created_at                   :datetime         not null
#  updated_at                   :datetime         not null
#  entry_id(FK -> wiki_entries) :integer          not null
#  team_id                      :integer          not null
#  ticket_id                    :integer          not null
#
# Indexes
#
#  index_wiki_entry_ticket_refs_on_entry_id                (entry_id)
#  index_wiki_entry_ticket_refs_on_ticket_id_and_entry_id  (ticket_id,entry_id) UNIQUE
#
class WikiEntryTicketRef < ActiveRecord::Base
  attr_accessor :updated_by

  belongs_to :ticket
  belongs_to :wiki_entry, foreign_key: :entry_id

  validates_uniqueness_of :ticket_id, scope: :entry_id

  after_create  -> { create_operate_log(:link) }
  after_destroy -> { create_operate_log(:unlink) }

  private

  def create_operate_log(type)
    t      = ticket.presence || Ticket.find_by(id: ticket_id)
    actor  = updated_by.presence || t&.updated_by
    action = type == :link ? OperateLogs::ActionCode::TICKET_LINK_WIKI : OperateLogs::ActionCode::TICKET_UNLINK_WIKI
    return unless t

    OperateLogs::Writers::TicketWriter.record(
      ticket: t,
      user:   actor,
      action: action,
      after:  wiki_entry
    )
  end
end
