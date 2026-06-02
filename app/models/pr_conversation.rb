# == Schema Information
#
# Table name: pr_conversations
#
#  id                   :integer          not null, primary key
#  public_state         :integer          default(0), not null
#  resource_object_type :string(191)      not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  owner_id             :integer
#  pull_request_id      :integer          not null
#  resource_object_id   :integer          not null
#
# Indexes
#
#  pr_conversation_resource_uniq_key  (resource_object_id,resource_object_type) UNIQUE
#  pr_conversation_select_key         (pull_request_id,id,updated_at)
#

class PrConversation < ActiveRecord::Base
  STATE_PUBLIC = 1
  STATE_PRIVATE = 0

  validates_presence_of :public_state, :created_at, :updated_at, :resource_object_id, :pull_request_id
  validates_presence_of :owner_id, if: Proc.new { |conversation| conversation.resource_object_type == 'PrReview' }
  validates_inclusion_of :public_state, in: [ STATE_PRIVATE, STATE_PUBLIC ]
  validates_uniqueness_of :resource_object_id, scope: [ :resource_object_type ]

  belongs_to :pull_request
  belongs_to :owner, foreign_key: :owner_id, class_name: 'User', required: false
  belongs_to :resource_object, polymorphic: true

  def reset_update_time
    self.update(updated_at: Time.now)
  end
end
