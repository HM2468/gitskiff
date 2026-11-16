module PathHistory
  extend ActiveSupport::Concern

  def redirect_enabled_for_repo?(repo_id)
    return false if repo_id.to_i <= 0

    redirect_repo = Repo.find_by(id: repo_id)
    return false if redirect_repo.nil? || redirect_repo.namespace_id.to_i <= 0

    redirect_enabled_for_space?(redirect_repo.namespace_id)
  end

  def redirect_enabled_for_space?(space_id)
    space_id.to_i > 0
  end

  def change_path_threshold
    10
  end

  def record_new_or_boundary_data(init_data, boundary_record, history_param)
    record_time = Time.current
    if boundary_record.present?
      boundary_record.update!(history_param.merge(applied_time: record_time))
    else
      init_data.assign_attributes(history_param)
      init_data.applied_time = record_time
      init_data.save!
    end
  end
end
