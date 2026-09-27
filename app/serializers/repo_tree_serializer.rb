# frozen_string_literal: true

# One directory level (Repos::TreeService payload): folders, files, submodules,
# the latest commit touching the directory and its README.
class RepoTreeSerializer
  include Alba::Resource

  attributes :ref, :path, :add_readme_tip, :file_list_empty, :recent_commit,
             :readme, :up_dir, :up_dir_path, :tree
end
