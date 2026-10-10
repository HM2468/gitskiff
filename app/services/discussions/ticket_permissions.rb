# frozen_string_literal: true

module Discussions
  class TicketPermissions < Permissions
    def readable?
      can?(user, :read_ticket, subject)
    end

    def commentable?
      writable? && can?(user, :create_comment, subject)
    end

    def comment_deletable?(comment)
      writable? && can?(user, :destroy, comment)
    end

    # Personal-repo issues have neither a team nor an attachment-enabled repo
    def attachable?
      writable? && upload_namespace.compact.present? && can?(user, :modify_ticket, subject)
    end

    def attachment_deletable?(attach_file)
      writable? && (attach_file.user_id == user&.id || can?(user, :delete_ticket, subject))
    end

    def upload_namespace
      repo = subject.repo if subject.in_repo?
      team = subject.team if subject.team_scoped?
      repo = nil if team.nil? && !repo&.can_add_attach?
      { repo:, team: }
    end
  end
end
