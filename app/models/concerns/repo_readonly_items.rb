module RepoReadonlyItems
  extend ActiveSupport::Concern

  def can_readonly?
    repo_info&.can_readonly
  end

  def paid_team_and_can_readonly?
    is_paid_team_repo? && can_readonly?
  end

  def readonly_items_under_branch(branch)
    readonly_items.where(branch:)
  end

  def clean_readonly_items
    readonly_items.destroy_all
  end

  def clean_readonly_items_under_branch(branch)
    readonly_items_under_branch(branch).destroy_all
  end

  def remove_readonly_item_under_branch(branch, path)
    readonly_items_under_branch(branch).find_by_path!(path).destroy
  end

  def path_readonly?(branch, path)
    return false unless paid_team_and_can_readonly?
    path = handle_readonly_args(branch, path)
    ReadonlyItem.path_readonly?(@exist_readonly_items, path)
  end

  def dir_path_include_readonly?(branch, dir_path)
    return false unless paid_team_and_can_readonly?
    dir_path = handle_readonly_args(branch, dir_path)
    ReadonlyItem.dir_path_include_readonly?(@exist_readonly_items, dir_path)
  end

  def handle_readonly_args(branch, path)
    build_exist_readonly_items(branch)
    handle_readonly_path(path)
  end

  def build_exist_readonly_items(branch)
    @exist_readonly_items ||= readonly_items_under_branch(branch)
  end

  def handle_readonly_path(path)
    path_is_dir = path.last == '/'
    path = Gitskiff::Git::PathHelper.normalize_path!(path)
    path_is_dir ? "#{path}/" : path
  end
end
