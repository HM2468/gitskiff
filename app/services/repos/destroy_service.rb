# frozen_string_literal: true

module Repos
  class DestroyService < ApplicationService
    def initialize(repo, current_user, request: nil)
      @repo         = repo
      @current_user = current_user
      @request      = request
    end

    def execute
      unless can?(current_user, :destroy, @repo)
        return ServiceResponse.error(message: 'You do not have permission to delete this repository', http_status: 403)
      end

      destroy_with_forks(@repo)
      ServiceResponse.success
    end

    private

    def destroy_with_forks(repo)
      repo.descendants.each { |fork| destroy_one(fork) }
      destroy_one(repo)
    end

    def destroy_one(repo)
      repo.operator = @current_user
      repo.request  = @request
      cleanup_orphan_deploy_keys(repo)
      repo.destroy
    end

    def cleanup_orphan_deploy_keys(repo)
      DeployKeysRepo.where(repo_id: repo.id).each do |dkr|
        DeployKey.find(dkr.deploy_key_id).destroy if DeployKeysRepo.where(deploy_key_id: dkr.deploy_key_id).count == 1
      end
    end
  end
end
