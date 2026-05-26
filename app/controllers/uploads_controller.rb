# frozen_string_literal: true

class UploadsController < ApplicationController
  before_action :login_required

  MAX_SIZE = 100.megabytes

  # POST /uploads/stage
  # Uploads a single file to MinIO as a temporary staged file.
  # Returns { id, name, size } — caller stores the id and submits it later.
  def stage
    upload = params[:file]
    return render json: { error: t('repos.blob.upload_no_files') }, status: :unprocessable_entity if upload.blank?

    if upload.size > MAX_SIZE
      return render json: {
        error: t('repos.blob.upload_file_too_large',
                 name: upload.original_filename,
                 max: helpers.number_to_human_size(MAX_SIZE))
      }, status: :unprocessable_entity
    end

    repo     = load_repo_from_params
    team     = load_team_from_params
    namespace = repo || team

    if namespace.nil?
      return render json: { error: t('common.forbidden') }, status: :unprocessable_entity
    end

    attach_file = AttachFile.upload_attach_file(
      upload:      upload,
      user:        current_user,
      repo:        repo,
      team:        team,
      attach_type: 'GitUpload'
    )

    CleanupGitUploadWorker.register(
      current_user.id,
      namespace.class.name,
      namespace.id,
      attach_file.id
    )

    render json: { id: attach_file.id, name: attach_file.name, size: attach_file.size },
           status: :created
  rescue StandardError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def load_repo_from_params
    return nil if params[:repo_path].blank?
    repo = Repo.find_with_namespace(params[:repo_path])
    return nil unless repo && can?(current_user, :push_code, repo)
    repo
  end

  def load_team_from_params
    return nil if params[:team_path].blank?
    team = Team.find_by(path: params[:team_path])
    return nil unless team && can?(current_user, :access, team)
    team
  end
end
