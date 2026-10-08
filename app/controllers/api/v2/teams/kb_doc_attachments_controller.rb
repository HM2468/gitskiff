# frozen_string_literal: true

# Attachments of a team knowledge base doc. Same read rules as the doc itself;
# uploading needs write access to it.
class Api::V2::Teams::KbDocAttachmentsController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::KbScoped
  include Api::V2::Attachable

  private

  def load_attachable
    @attachable = readable_entry!(params[:id], 'WikiSpace')
  end

  def attachable_writable? = @attachable.can_write?(current_user)

  def attachment_storage = { repo: nil, team: @team }

  def attachment_location(file)
    api_v2_team_kb_doc_attachment_url(params[:team_namespace], @attachable.id, file.id)
  end
end
