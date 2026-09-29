# frozen_string_literal: true

# Team knowledge base folders. Deleting is permanent (no recycle bin) and
# only allowed to the folder's creator; the folder must be empty.
class Api::V2::Teams::KbFoldersController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::KbScoped

  requires_scope 'team:write'

  # POST /api/v2/teams/:team_namespace/kb/folders
  def create
    folder = entry_service.create_folder(name: params[:name], parent_id: target_parent_id)
    render_created(folder, as: :kb_entry,
                           location: api_v2_team_kb_folder_url(params[:team_namespace], folder.id))
  end

  # PATCH /api/v2/teams/:team_namespace/kb/folders/:id
  def update
    folder = rename_and_move!(readable_entry!(params[:id], 'Folder'))
    render_resource(folder, as: :kb_entry)
  end

  # DELETE /api/v2/teams/:team_namespace/kb/folders/:id
  def destroy
    entry_service.hard_destroy!(readable_entry!(params[:id], 'Folder'))
    head :no_content
  end
end
