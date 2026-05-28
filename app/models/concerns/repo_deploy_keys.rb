module RepoDeployKeys
  extend ActiveSupport::Concern

  def exist_deploy_key_id?(deploy_key_id)
    deploy_keys_repo(deploy_key_id).present?
  end

  def insert_deploy_key_id(deploy_key_id)
    deploy_keys_repos.create!(deploy_key_id:)
  end

  def delete_deploy_key(deploy_key_id)
    deploy_keys_repo(deploy_key_id).try(:delete)
  end

  def deploy_keys_repo(deploy_key_id)
    deploy_keys_repos.find_by_deploy_key_id(deploy_key_id)
  end
end
