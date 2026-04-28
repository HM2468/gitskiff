# frozen_string_literal: true

class RepoTreeSerializer
  def initialize(data)
    @data = data
  end

  def as_json
    @data.slice(
      :ref, :path,
      :add_readme_tip, :file_list_empty,
      :recent_commit,
      :readme,
      :up_dir, :up_dir_path,
      :tree
    ).transform_keys(&:to_s)
  end
end
