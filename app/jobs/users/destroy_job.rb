# frozen_string_literal: true

class Users::DestroyJob < ApplicationJob
  queue_as :destroy_user
  sidekiq_options retry: 3

  def perform(user_id, state_was = :active)
    user = User.find_by_id(user_id)
    return if user.nil?

    has_active_email = user.has_active_email?
    real_email = user.email
    real_username = user.username

    User.transaction do
      destroy_associations_data(user)

      Array(user.namespaces).each do |namespace|
        namespace.destroy
      end
      user.namespaces.reload
      user.reload_namespace

      unless user.username.end_with?('.del')
        # The user's namespaces were deleted above. Saving through User's
        # callbacks would recreate a namespace with the anonymized username;
        # update the terminal identity fields directly instead.
        user.update_columns(
          username: "#{user.username}#{destroy_suffix}",
          name: 'User logged out',
          updated_at: Time.current
        )
        user.remove_avatar!
      end
    end

    user.update_column(:email, "#{user.email}#{destroy_suffix}") unless user.email.end_with?('.del')

    send_cancellation_email(real_email, real_username) if has_active_email
  rescue => exception
    user.update_column(:state, state_was) unless user.username.end_with?('.del')
    raise exception
  end

  private

  def destroy_associations_data(user)
    user.class.reflections.except('tickets', 'ticket_collaborators', 'pull_requests', 'attach_files', 'releases', 'events',
      'comment', 'repos').each do |obj, relation|
      if [ :has_one, :has_many ].include?(relation.macro)
        case relation.options[:dependent]
        when :destroy
          Array(user.send(obj)).each(&:destroy)
        when :delete_all
          Array(user.send(obj)).each(&:delete)
        else
          next
        end
      end
    end
  end

  def send_cancellation_email(email, username)
    User.new(email:, username:).cancellation_notify
  end

  def destroy_suffix
    @destroy_suffix ||= ".#{Time.current.to_i}.del"
  end
end
