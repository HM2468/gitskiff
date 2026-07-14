# frozen_string_literal: true

class NamespacesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_namespace, only: :update
  before_action :authorize_namespace_owner!, only: :update

  # GET /namespaces
  def index
    user_ns = {
      name:      current_user.name.presence || current_user.username,
      kind:      'user',
      avatar:    render_to_string(partial: 'shared/avatar', locals: { subject: current_user, size: :xs }, formats: [ :html ]),
      dashboard: user_dashboard_path(current_user.username)
    }

    team_ns = current_user.teams.order(updated_at: :desc).map do |team|
      ns_path = team.complete_path.presence || team.path
      {
        name:      team.name,
        kind:      'team',
        avatar:    render_to_string(partial: 'shared/avatar', locals: { subject: team, size: :xs }, formats: [ :html ]),
        dashboard: team_dashboard_path(ns_path)
      }
    end

    render json: { namespaces: [ user_ns ] + team_ns }
  end

  # GET /namespaces/:available
  def available
    ns = params[:ns].to_s.strip
    available, message, code =
      if ns.blank?
        [ false, 'Address cannot be empty', Namespace::PATH_ERROR_CODE[:path_blank] ]
      elsif !Gitskiff::Regex.front_path_regex.match?(ns)
        [
          false,
          'The address only allows letters, numbers, underscores (_), hyphens (-), at least 2 characters long, must start with a letter, and cannot end with a special character.',
          Namespace::PATH_ERROR_CODE[:path_format]
        ]
      elsif Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS.include?(ns.downcase) || Namespace.path_taken?(ns)
        [ false, 'Address already exists', Namespace::PATH_ERROR_CODE[:path_existed] ]
      else
        [ true, 'Address valid', Namespace::PATH_ERROR_CODE[:valid_path] ]
      end

    render json: {
      available:,
      message:,
      code:
    }
  end

  # PUT /namespaces/:id/update
  def update
    if @namespace.update(namespace_params)
      flash[:notice] = 'Namespace settings updated.'

      respond_to do |format|
        format.html { redirect_back fallback_location: dashboard_path_for }
        format.json do
          render json: {
            id:             @namespace.id,
            initial_branch: @namespace.initial_branch
          }
        end
      end
    else
      flash[:alert] = @namespace.errors.full_messages.to_sentence

      respond_to do |format|
        format.html { redirect_back fallback_location: dashboard_path_for }
        format.json { render json: { errors: @namespace.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  private

  def set_namespace
    @namespace = Namespace.find(params[:id])
  end

  def authorize_namespace_owner!
    return if current_user&.super_admin?
    return if @namespace.owner_id == current_user.id

    render_403
  end

  def namespace_params
    params.permit(:initial_branch)
  end
end
