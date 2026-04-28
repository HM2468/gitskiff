# == Schema Information
#
# Table name: repo_contributions
#
#  id                  :integer          not null, primary key
#  code_percent        :float            not null
#  code_rank           :float            not null
#  composite_percent   :float            not null
#  composite_rank      :float            not null
#  dev_percent         :float            not null
#  dev_rank            :float            not null
#  maintenance_percent :float            not null
#  maintenance_rank    :float            not null
#  updated_date        :date             not null
#  created_at          :datetime
#  updated_at          :datetime
#  repo_id             :bigint(8)        not null
#  user_id             :bigint(8)        not null
#
# Indexes
#
#  index_contribution_on_rid_uid_updated_date  (repo_id,user_id,updated_date)
#  index_contribution_on_rid_updated_date_uid  (repo_id,updated_date,user_id) UNIQUE
#

class RepoContribution < ActiveRecord::Base
  belongs_to :repo
  belongs_to :user

  MAX_COUNT = 2

  scope :latest, -> { order(updated_date: :desc) }
  scope :offset_data, ->(user_id) { self.where(user_id:).latest.offset(MAX_COUNT - 1) }


  def statistic
    as_json(only: %i[
      composite_percent
      composite_rank
      code_percent
      code_rank
      maintenance_percent
      maintenance_rank
      vitality_percent
      dev_percent
      dev_rank
    ])
  end
end
