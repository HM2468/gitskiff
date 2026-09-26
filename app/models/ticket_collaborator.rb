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
#  idx_ticket_collab_user        (user_id)
#  uq_ticket_collab_ticket_user  (ticket_id,user_id) UNIQUE
#

class TicketCollaborator < ActiveRecord::Base
  attr_accessor :current_user_id, :updated_through_object

  belongs_to :ticket, touch: true
  belongs_to :user

  validates :ticket_id, presence: true
  validates :user_id, presence: true

  after_create :on_ticket_collaborator_create
  after_destroy :on_ticket_collaborator_destroy
  after_commit :on_ticket_collaborator_commit

  private

  def on_ticket_collaborator_create
    create_operate_log(:assign)
  end

  def on_ticket_collaborator_destroy
    create_operate_log(:unassign)
  end

  def on_ticket_collaborator_commit
    if transaction_include_any_action?([ :create ])
      EventBus.publish('ticket.collaborator_added', actor: User.find_by(id: current_user_id), subject: ticket, team: ticket.team,
                                                     metadata: { 'collaborator_id' => user_id })
    elsif transaction_include_any_action?([ :destroy ])
      EventBus.publish('ticket.collaborator_removed', actor: User.find_by(id: current_user_id), subject: ticket, team: ticket.team,
                                                       metadata: { 'collaborator_id' => user_id })
    end
  end

  def create_operate_log(type)
    action = type == :assign ? OperateLogs::ActionCode::TICKET_ADD_COLLABORATOR : OperateLogs::ActionCode::TICKET_REMOVE_COLLABORATOR
    OperateLogs::Writers.record(
      ticket,
      user:    User.find_by(id: current_user_id),
      action:,
      after:   user,
      through: updated_through_object
    )
  end
end
