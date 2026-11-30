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
#  idx_ticket_links_ticket                 (ticket_id)
#  idx_ticket_links_tid                    (target_id)
#  uq_ticket_links_ticket_tid_source_type  (ticket_id,target_id,source_type) UNIQUE
#

class TicketLink < ActiveRecord::Base
  NORMAL = 'normal'

  REF_TYPES = [ NORMAL ].freeze

  SOURCE_TICKET       = 'Ticket'
  SOURCE_PULL_REQUEST = 'PullRequest'

  attr_accessor :updated_by_id, :updated_through_object

  # ticket_id is the id of the linking side: the source ticket for a ticket
  # link (source_type 'Ticket') or the pull request for a PR link
  # (source_type 'PullRequest'). Both associations below read that column.
  belongs_to :ticket,        class_name: 'Ticket',      foreign_key: :ticket_id, optional: true
  belongs_to :pull_request,  class_name: 'PullRequest', foreign_key: :ticket_id, optional: true
  belongs_to :target_ticket, class_name: 'Ticket',      foreign_key: :target_id
  belongs_to :actor,         class_name: 'User',        foreign_key: :author_id, optional: true

  scope :ticket_ticket, -> { where(source_type: SOURCE_TICKET) }
  scope :pr_ticket,     -> { where(source_type: SOURCE_PULL_REQUEST) }

  validates :ref_type, inclusion: { in: REF_TYPES }
  validate  :source_exists

  after_create  -> { create_operate_log(:create) }
  after_destroy -> { create_operate_log(:destroy) }
  after_update  -> { create_operate_log(:update) }

  def source_exists
    if pr_link_ticket?
      errors.add(:pull_request, 'must exist') unless PullRequest.where(id: ticket_id).exists?
    else
      errors.add(:ticket, 'must exist') unless Ticket.where(id: ticket_id).exists?
    end
  end

  def pr_link_ticket?
    source_type == SOURCE_PULL_REQUEST
  end

  def ticket_link_ticket?
    source_type == SOURCE_TICKET
  end

  def direction(ticket)
    target_id == ticket.id ? 'incoming' : 'outgoing'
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
        update:  OperateLogs::ActionCode::TICKET_CHANGE_LINK_TICKET
      }
      code = action_map[action.to_sym]
      return if code.blank?

      source = Ticket.find_by_id(ticket_id)
      OperateLogs::Writers.record(
        source || Ticket.new(id: ticket_id),
        user: actor, action: code, after: t, through: updated_through_object
      )

    elsif pr_link_ticket? && action != :update
      pr = PullRequest.find_by_id(ticket_id)
      return unless pr

      pr_code     = action == :create ? OperateLogs::ActionCode::PR_LINK_TICKET   : OperateLogs::ActionCode::PR_UNLINK_TICKET
      ticket_code = action == :create ? OperateLogs::ActionCode::TICKET_LINK_PR   : OperateLogs::ActionCode::TICKET_UNLINK_PR

      OperateLogs::Writers.record(pr,    user: actor, action: pr_code,     after_change_id: t.id, after_change_value: t.ident)
      OperateLogs::Writers.record(t,     user: actor, action: ticket_code, after: pr)
    end
  end
end
