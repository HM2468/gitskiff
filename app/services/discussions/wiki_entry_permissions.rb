# frozen_string_literal: true

module Discussions
  class WikiEntryPermissions < Permissions
    def readable?
      subject.can_read?(user)
    end

    def commentable?
      writable? && readable?
    end

    def comment_deletable?(comment)
      writable? && (comment.author_id == user&.id || can?(user, :destroy, subject))
    end

    def attachable?
      writable? && subject.can_write?(user)
    end

    def attachment_deletable?(attach_file)
      writable? && (attach_file.user_id == user&.id || subject.can_write?(user))
    end

    def upload_namespace
      { repo: nil, team: subject.team }
    end
  end
end
