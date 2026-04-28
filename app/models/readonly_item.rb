# == Schema Information
#
# Table name: readonly_items
#
#  id         :integer          not null, primary key
#  branch     :string(191)
#  path       :string(191)
#  created_at :datetime
#  updated_at :datetime
#  creator_id :integer
#  repo_id    :integer
#
# Indexes
#
#  index_readonly_items_on_repo_id_and_branch_and_path  (repo_id,branch,path)
#

class ReadonlyItem < ActiveRecord::Base
  belongs_to :repo
  scope :get_items_by_repo_and_branch, ->(repo_id, branch) { where(repo_id:, branch:) }

  scope :get_items_by_repo, ->(repo_id) { where(repo_id:) }

  INDEX_BEGIN_WITH_READONLY_DIR = 0

  def self.path_readonly?(readonly_items, path)
    readonly_items.find do |item|
      if item.path.last == '/'
        "#{path}/".index(item.path) == INDEX_BEGIN_WITH_READONLY_DIR
      else
        path == item.path
      end
    end.present?
  end

  def self.dir_path_include_readonly?(readonly_items, dir_path)
    readonly_items.find do |item|
      item[:path].start_with? dir_path
    end.present?
  end
end
