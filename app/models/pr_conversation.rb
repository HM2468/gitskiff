# == Schema Information
#
# Table name: pr_conversations
#
#  id                   :integer          not null, primary key
#  resource_object_type :string           not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  pull_request_id      :integer          not null
#  resource_object_id   :integer          not null
#
# Indexes
#
#  pr_conversation_resource_uniq_key  (resource_object_id,resource_object_type) UNIQUE
#  pr_conversation_select_key         (pull_request_id,id,updated_at)
#

class PrConversation < ActiveRecord::Base
  validates_presence_of :created_at, :updated_at, :resource_object_id, :pull_request_id
  validates_uniqueness_of :resource_object_id, scope: [ :resource_object_type ]

  belongs_to :pull_request
  belongs_to :resource_object, polymorphic: true

  def reset_update_time
    self.update(updated_at: Time.current)
  end
end
