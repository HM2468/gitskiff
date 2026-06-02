# == Schema Information
#
# Table name: user_pinned_repos(Pinned repositories for users)
#
#  id         :integer          not null, primary key
#  order      :integer          not null
#  created_at :datetime
#  updated_at :datetime
#  repo_id    :integer          not null
#  user_id    :integer          not null
#
# Indexes
#
#  index_user_pinned_repos_on_repo_id_and_user_id  (repo_id,user_id) UNIQUE
#  index_user_pinned_repos_on_user_id_and_order    (user_id,order)
#

class UserPinnedRepo < ActiveRecord::Base
  belongs_to :user
  belongs_to :repo
end
