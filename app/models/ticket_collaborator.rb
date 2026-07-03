# == Schema Information
#
# Table name: ticket_collaborators(Issue collaborators)
#
#  id         :integer          not null, primary key
#  created_at :datetime
#  updated_at :datetime
#  ticket_id  :integer          not null
#  user_id    :integer          not null
#
# Indexes
#
#  index_ticket_collaborators_on_ticket_id_and_user_id  (ticket_id,user_id) UNIQUE
#  index_ticket_collaborators_on_user_id                (user_id)
#

class TicketCollaborator < ActiveRecord::Base
  attr_accessor :current_user_id, :updated_through_object, :skip_automation_rule

  belongs_to :ticket, touch: true
  belongs_to :user

  validates :ticket_id, presence: true
  validates :user_id, presence: true

  after_create :on_ticket_collaborator_create
  after_destroy :on_ticket_collaborator_destroy
  after_commit :on_ticket_collaborator_commit
  after_commit :dispatch_automation_events

  private

  def on_ticket_collaborator_create
    create_operate_log(:assign)
  end

  def on_ticket_collaborator_destroy
    create_operate_log(:unassign)
  end

  def on_ticket_collaborator_commit
    if transaction_include_any_action?([ :create ])
      EventBus.publish('ticket.collaborator_added', actor: User.find_by(id: current_user_id), subject: ticket, team: ticket.team)
    elsif transaction_include_any_action?([ :destroy ])
      EventBus.publish('ticket.collaborator_removed', actor: User.find_by(id: current_user_id), subject: ticket, team: ticket.team)
    end
  end

  def create_operate_log(type)
    action = type == :assign ? OperateLogs::ActionCode::TICKET_ADD_COLLABORATOR : OperateLogs::ActionCode::TICKET_REMOVE_COLLABORATOR
    OperateLogs::Writers::TicketWriter.record(
      ticket:  ticket,
      user:    User.find_by(id: current_user_id),
      action:  action,
      after:   user,
      through: updated_through_object
    )
  end

  def dispatch_automation_events
    return if skip_automation_rule
    ticket = self.ticket
    return if ticket.blank?
    collaborator_changes =
      if transaction_include_any_action?([ :create ])
        { collaborator_action_kind: 'add', user_id: }
      elsif transaction_include_any_action?([ :destroy ])
        { collaborator_action_kind: 'remove', user_id: }
      end

    if collaborator_changes.present? && Gitskiff::SafeRequestStore.store[:current_user].present?
      dispatch_params = {
        team_id: ticket.team_id,
        trigger_user_id: Gitskiff::SafeRequestStore.store[:current_user].id,
        event_params: collaborator_changes
      }
      Automation::EventDispatcher.call('updated_ticket_field', ticket, dispatch_params)
    end
  end
end
