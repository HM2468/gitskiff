# frozen_string_literal: true

module TicketCollaboratorSync
  extend ActiveSupport::Concern

  def add_collaborator(user_id)
    collaborator = ticket_collaborators.find_or_initialize_by(user_id:)
    collaborator.current_user_id          = updated_by_id
    collaborator.updated_through_object   = updated_through_object
    collaborator.save
  end

  def remove_collaborator(user_id)
    collaborator = ticket_collaborators.find_by(user_id:)
    return unless collaborator

    collaborator.current_user_id         = updated_by_id
    collaborator.updated_through_object  = updated_through_object
    collaborator.destroy
  end

  private

  def sync_collaborator_ids
    TicketCollaborator.transaction do
      new_ids = collaborator_ids.map(&:to_i).uniq
      old_ids = ticket_collaborators.pluck(:user_id)

      remove_ids = old_ids - new_ids
      add_ids    = new_ids - old_ids

      if remove_ids.present?
        ticket_collaborators.where(user_id: remove_ids).each do |c|
          c.current_user_id         = updated_by_id
          c.updated_through_object  = updated_through_object
          c.destroy
        end
      end

      if add_ids.present?
        allowed_ids = can_assignee_users.map(&:id)
        (add_ids & allowed_ids).each do |uid|
          ticket_collaborators.create(
            user_id: uid,
            current_user_id: updated_by_id,
            updated_through_object:
          )
        end
      end
    end
  end
end
