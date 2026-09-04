# frozen_string_literal: true

# Generic "upload now, attach later" endpoint for any AttachFile-backed
# model. The caller uploads a file and gets back an id; that id is then
# submitted alongside the parent form (e.g. `attach_id_array[]`) and the
# owning service links it to the real record once that record exists.
#
# This is deliberately not the same as UploadsController#stage, which has
# "staged + auto-cleanup after 1h" semantics for Repo blob uploads. Here the
# upload becomes a permanent AttachFile immediately; if the caller's form
# submission never happens, the attachment is simply orphaned (same behavior
# Releases already had before this endpoint existed).
#
# To support a new target, add an entry to TARGETS below.
class AttachmentsController < ApplicationController
  before_action :authenticate_user!
  before_action :load_target

  TARGETS = {
    'Release' => { repo_param: :repo_path, action: :push_code }
  }.freeze

  # POST /attachments
  def create
    upload = params[:file]
    return render json: { error: 'Missing file' }, status: :unprocessable_entity if upload.blank?

    attach_file = AttachFile.upload_attach_file(
      upload:,
      user: current_user,
      repo: @repo,
      attach_type: @target_type
    )

    render json: {
      id: attach_file.id,
      name: attach_file.name,
      size: attach_file.size,
      url: attach_file.url
    }, status: :created
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.join(', ') }, status: :unprocessable_entity
  rescue StandardError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def load_target
    @target_type = params[:target_type].to_s
    target = TARGETS[@target_type]
    return render json: { error: "Unsupported target_type: #{@target_type}" }, status: :unprocessable_entity if target.blank?

    @repo = Repo.find_with_namespace(params[target[:repo_param]].to_s)
    return render json: { error: 'Repo not found' }, status: :not_found if @repo.blank?

    render json: { error: t('common.forbidden') }, status: :forbidden unless can?(current_user, target[:action], @repo)
  end
end
