module PathHistory
  extend ActiveSupport::Concern

  def redirect_enabled_for_repo?(repo_id)
    return false if repo_id.to_i <= 0

    redirect_repo = Repo.find_by(id: repo_id)
    return false if redirect_repo.nil? || redirect_repo.namespace_id.to_i <= 0

    redirect_enabled_for_space?(redirect_repo.namespace_id)
  end

  #   {
  #     "ENABLE_ALL": false,
  #     "ENABLE_SPACE_ID_SET": [1, 2],
  #     "CHANGE_THRESHOLD": 10
  #   }
  def redirect_enabled_for_space?(space_id)
    return false if space_id.to_i <= 0

    history_path_redirect_settings = Setting.value_to_json(Setting::HISTORY_PATH_REDIRECT).to_h
    return true if history_path_redirect_settings['ENABLE_ALL'].nil? || history_path_redirect_settings['ENABLE_ALL'] == true

    history_path_redirect_settings['ENABLE_SPACE_ID_SET'].is_a?(Array) && history_path_redirect_settings['ENABLE_SPACE_ID_SET'].include?(space_id)
  end

  #   {
  #     "ENABLE_ALL": false,
  #     "ENABLE_SPACE_ID_SET": [1, 2],
  #     "CHANGE_THRESHOLD": 10
  #   }
  def change_path_threshold
    history_path_redirect_settings = Setting.value_to_json(Setting::HISTORY_PATH_REDIRECT).to_h
    history_path_redirect_settings['CHANGE_THRESHOLD'].nil? ? 10 : history_path_redirect_settings['CHANGE_THRESHOLD'].to_i
  end

  def record_new_or_boundary_data(init_data, boundary_record, history_param)
    record_time = DateTime.now
    if boundary_record.present?
      boundary_record.applied_time = record_time
      boundary_record.update(history_param)
    else
      init_data.applied_time = record_time
      init_data.save(history_param)
    end
  end
end
