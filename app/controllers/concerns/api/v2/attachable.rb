# frozen_string_literal: true

# Attachments (AttachFile) of one resource, nested under the resource's own URL
# (.../releases/:id/attachments[/:attachment_id] and the like). Include after
# the concern that loads the repo / team. The including controller defines:
# - #load_attachable          — sets @attachable; 404 when it is not readable
# - #attachable_writable?     — write access to @attachable (uploads, renames and
#                               deletes answer 403 without it)
# - #attachment_storage       — { repo:, team: } the uploaded file is stored under
# - #attachment_location(file) — URL of a new attachment
# Renaming and deleting additionally need to be the uploader.
module Api::V2::Attachable
  extend ActiveSupport::Concern

  included do
    requires_scope 'attachment:read', only: %i[index show]
    requires_scope 'attachment:write', only: %i[create update destroy]

    rescue_from ActiveRecord::RecordInvalid, with: ->(e) { validation_failed(e.record.errors.full_messages.map(&:strip).to_sentence) }

    before_action :load_attachable
    before_action :load_attachment, only: %i[show update destroy]
  end

  # GET .../attachments
  def index
    render_collection(attachable_files.includes(:user).order(:id), as: :attachment)
  end

  # GET .../attachments/:attachment_id
  def show
    render_resource(@attachment, as: :attachment)
  end

  # POST .../attachments (multipart, field `file`)
  def create
    return forbidden unless attachable_writable?

    upload = params.require(:file)
    return validation_failed('file must be a file upload', { file: [ 'is invalid' ] }) unless upload.respond_to?(:original_filename)
    return name_taken if attachable_files.exists?(name: upload.original_filename)

    file = AttachFile.upload_attach_file(upload:, user: current_user, **attachment_storage,
                                         attach_type: @attachable.class.name, attach_id: @attachable.id)
    render_created(file, as: :attachment, location: attachment_location(file))
  end

  # PATCH .../attachments/:attachment_id  { name }
  def update
    return unless authorize_uploader!

    name = params[:name].to_s.strip
    return validation_failed('name is required', { name: [ 'is missing' ] }) if name.blank?
    return name_taken if attachable_files.where.not(id: @attachment.id).exists?(name:)

    @attachment.update!(name:)
    render_resource(@attachment, as: :attachment)
  end

  # DELETE .../attachments/:attachment_id
  # Permanent: the stored file is removed as well
  def destroy
    return unless authorize_uploader!

    @attachment.destroy!
    head :no_content
  end

  private

  def attachable_files
    AttachFile.where(attachable_type: @attachable.class.name, attachable_id: @attachable.id)
  end

  def load_attachment
    @attachment = attachable_files.find(params[:attachment_id])
  end

  def authorize_uploader!
    if !attachable_writable?
      forbidden
    elsif @attachment.user_id != current_user.id
      render_error('Only the uploader can modify this attachment', :forbidden)
    else
      return true
    end
    false
  end

  def name_taken
    render_error('An attachment with this name already exists', :conflict)
  end
end
