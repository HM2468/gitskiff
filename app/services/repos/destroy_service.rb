# frozen_string_literal: true

module Repos
  class DestroyService < Service::RepoBase
    # authorized: the caller already checked the permission (the admin
    # Repositories panel, Admin::ReposController), so the repo policy is skipped
    def initialize(repo, current_user, request: nil, authorized: false)
      @repo         = repo
      @current_user = current_user
      @request      = request
      @authorized   = authorized
    end

    def call
      unless @authorized || can?(current_user, :destroy, @repo)
        return ServiceResponse.error(message: 'You do not have permission to delete this repository', http_status: 403)
      end

      destroy_one(@repo)
      ServiceResponse.success
    end

    private

    def destroy_one(repo)
      repo.operator = @current_user
      repo.request  = @request
      cleanup_orphan_deploy_keys(repo)
      repo.destroy
    end

    def cleanup_orphan_deploy_keys(repo)
      RepoKeyRef.where(repo_id: repo.id).each do |dkr|
        DeployKey.find(dkr.deploy_key_id).destroy if RepoKeyRef.where(deploy_key_id: dkr.deploy_key_id).count == 1
      end
    end
  end
end
