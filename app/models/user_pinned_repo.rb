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
#  idx_user_pin_repo_user_order  (user_id,order)
#  uq_user_pin_repo_repo_user    (repo_id,user_id) UNIQUE
#

class UserPinnedRepo < ActiveRecord::Base
  belongs_to :user
  belongs_to :repo
end
