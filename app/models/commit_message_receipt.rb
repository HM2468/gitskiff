# == Schema Information
#
# Table name: commit_message_receipts
#
#  id         :bigint(8)        not null, primary key
#  commit_sha :string           not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  team_id    :bigint(8)        default(0), not null
#  user_id    :bigint(8)        not null
#
# Indexes
#
#  idx_commit_message_receipts_source  (user_id,team_id,commit_sha) UNIQUE
#
class CommitMessageReceipt < ActiveRecord::Base
end
