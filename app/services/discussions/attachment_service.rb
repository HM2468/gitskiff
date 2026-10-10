# frozen_string_literal: true

module Discussions
  # Attachments (AttachFile with attachable = subject) of a ticket or KB doc.
  #
  #   svc = Discussions::AttachmentService.new(wiki_entry, current_user, params)
  #   svc.list / svc.create / svc.destroy(attach_file_id)
  class AttachmentService < BaseService
    def list
      return forbidden unless permissions.readable?

      success(payload: cursor_page(subject.attach_files.includes(:user)))
    end

    # params[:files] — one or more uploaded files
    def create
      return forbidden unless permissions.attachable?

      uploads = Array(params[:files]).select { |f| f.respond_to?(:original_filename) }
      return error(I18n.t('discussions.attachments.no_file')) if uploads.empty?

      namespace = permissions.upload_namespace
      files = uploads.map do |upload|
        AttachFile.upload_attach_file(upload:, user: current_user, **namespace,
                                      attach_type: subject.class.name, attach_id: subject.id)
      end
      success(payload: { attach_files: files })
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence)
    end

    def destroy(attach_file_id)
      attach_file = subject.attach_files.find_by(id: attach_file_id)
      return not_found unless attach_file
      return forbidden unless permissions.attachment_deletable?(attach_file)

      attach_file.updated_by = current_user
      attach_file.destroy!
      success(payload: { attach_file: })
    end
  end
end
