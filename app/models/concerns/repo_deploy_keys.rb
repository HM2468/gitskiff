module RepoDeployKeys
  extend ActiveSupport::Concern

  def exist_deploy_key_id?(deploy_key_id)
    repo_key_ref(deploy_key_id).present?
  end

  def insert_deploy_key_id(deploy_key_id)
    repo_key_refs.create!(deploy_key_id:)
  end

  def delete_deploy_key(deploy_key_id)
    repo_key_ref(deploy_key_id).try(:delete)
  end

  def repo_key_ref(deploy_key_id)
    repo_key_refs.find_by_deploy_key_id(deploy_key_id)
  end
end
