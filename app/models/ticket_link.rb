# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_links
#
#  id          :bigint(8)        not null, primary key
#  ref_type    :string           default("normal"), not null
#  source_type :string           default("Ticket"), not null
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  author_id   :integer
#  target_id   :integer          not null
#  ticket_id   :integer          not null
#
# Indexes
#
#  index_ticket_links_on_source_target_unique  (ticket_id,target_id,source_type) UNIQUE
#  index_ticket_links_on_target_id             (target_id)
#  index_ticket_links_on_ticket_id             (ticket_id)
#

class TicketLink < ActiveRecord::Base
  NORMAL       = 'normal'
  PR_TICKET    = 'pr_ticket'    # PullRequest linked to a Ticket
  TICKET_TICKET = 'ticket_ticket' # Ticket linked to another Ticket

  REF_TYPES = [ NORMAL ].freeze

  SOURCE_TICKET      = 'Ticket'
  SOURCE_PULL_REQUEST = 'PullRequest'

  attr_accessor :updated_by_id, :updated_through_object

  belongs_to :ticket,        class_name: 'Ticket',      foreign_key: :ticket_id
  belongs_to :target_ticket, class_name: 'Ticket',      foreign_key: :target_id
  belongs_to :actor,         class_name: 'User',        foreign_key: :author_id

  scope :ticket_ticket, -> { where(source_type: SOURCE_TICKET) }
  scope :pr_ticket,     -> { where(source_type: SOURCE_PULL_REQUEST) }

  validates :ref_type, inclusion: { in: REF_TYPES }

  after_create  -> { create_operate_log(:create) }
  after_destroy -> { create_operate_log(:destroy) }
  after_update  -> { create_operate_log(:update) }

  def pr_link_ticket?
    source_type == SOURCE_PULL_REQUEST
  end

  def ticket_link_ticket?
    source_type == SOURCE_TICKET
  end

  def destroy(user = nil)
    self.updated_by_id = user.id if user.present?
    super()
  end

  def create_operate_log(action)
    t = target_ticket || Ticket.find_by_id(target_id)
    return if t.blank?

    actor = User.find_by(id: updated_by_id || author_id)

    if ticket_link_ticket?
      action_map = {
        create:  OperateLogs::ActionCode::TICKET_LINK_TICKET,
        destroy: OperateLogs::ActionCode::TICKET_UNLINK_TICKET,
        update:  OperateLogs::ActionCode::TICKET_CHLINK_TICKET
      }
      code = action_map[action.to_sym]
      return if code.blank?

      source = Ticket.find_by_id(ticket_id)
      OperateLogs::Writers::TicketWriter.record(
        ticket:  source || Ticket.new(id: ticket_id),
        user:    actor,
        action:  code,
        after:   t,
        through: updated_through_object
      )

    elsif pr_link_ticket? && action != :update
      pr = PullRequest.find_by_id(ticket_id)
      return unless pr

      pr_code     = action == :create ? OperateLogs::ActionCode::PR_LINK_TICKET   : OperateLogs::ActionCode::PR_UNLINK_TICKET
      ticket_code = action == :create ? OperateLogs::ActionCode::TICKET_LINK_PR   : OperateLogs::ActionCode::TICKET_UNLINK_PR

      OperateLogs::Writers::PrWriter.new(
        target: pr, user: actor,
        action_code: pr_code,
        after_change_id: t.id,
        after_change_value: t.ident
      ).write

      OperateLogs::Writers::TicketWriter.record(
        ticket: t,
        user:   actor,
        action: ticket_code,
        after:  pr
      )
    end
  end
end
