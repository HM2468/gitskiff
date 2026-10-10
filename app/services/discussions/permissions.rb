# frozen_string_literal: true

module Discussions
  # Per-subject rules for the activities / comments / attachments panel.
  # Subjects: Ticket (team tickets and repo issues) and WikiEntry (KB docs).
  class Permissions
    include PunditCan

    attr_reader :subject, :user

    def self.for(subject, user)
      case subject
      when Ticket    then TicketPermissions.new(subject, user)
      when WikiEntry then WikiEntryPermissions.new(subject, user)
      else raise ArgumentError, "Unsupported discussion subject: #{subject.class.name}"
      end
    end

    def initialize(subject, user)
      @subject = subject
      @user    = user
    end

    def comment_editable?(comment)
      writable? && comment.author_id == user&.id
    end

    # Owner namespace for new attachments, as AttachFile.upload_attach_file expects
    def upload_namespace
      raise NotImplementedError
    end

    private

    # Read-only subjects (recycled) accept no mutation at all
    def writable?
      subject.deleted_at.nil?
    end
  end
end
