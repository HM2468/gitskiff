# == Schema Information
#
# Table name: label_pull_request_refs(Pull request - label mappings)
#
#  id              :integer          not null, primary key
#  created_at      :datetime
#  updated_at      :datetime
#  label_id        :integer          not null
#  pull_request_id :integer          not null
#
# Indexes
#
#  index_label_pull_request_refs_on_label_id                      (label_id)
#  index_label_pull_request_refs_on_pull_request_id_and_label_id  (pull_request_id,label_id) UNIQUE
#

class LabelPullRequestRef < ActiveRecord::Base
  attr_accessor :updated_by

  validates :label, presence: true
  validates :pull_request, presence: true

  belongs_to :label, touch: true
  belongs_to :pull_request, touch: true

  after_create -> { create_operate_log(:add) }
  after_destroy -> { create_operate_log(:remove) }
  after_commit :expire_labels_cache

  def expire_labels_cache
    cache_key = LabelPullRequestRef.labels_cache_key(pull_request_id)
    Rails.cache.delete(cache_key)
  end

  def create_operate_log(type)
    actor  = updated_by.presence || pull_request.updated_by
    action = type == :add ? OperateLogs::ActionCode::PR_ADD_LABEL : OperateLogs::ActionCode::PR_REMOVE_LABEL
    OperateLogs::Writers.record(
      pull_request,
      user: actor, action: action,
      after_change_id: label.id, after_change_value: label.name
    )
  end

  class << self
    def labels_cache_key(pull_request_id)
      "pull_request_#{pull_request_id}_labels_cache_key"
    end

    def label_ids_cache(pull_request)
      Rails.cache.fetch(labels_cache_key(pull_request.id), expires_in: 1.day) do
        pull_request.label_pull_request_refs.map(&:label_id)
      end
    end

    def labels_with_cache(pull_request)
      begin
        retries ||= 0
        Label.find(label_ids_cache(pull_request))
      rescue ActiveRecord::RecordNotFound
        Rails.cache.delete(labels_cache_key(pull_request.id))
        retry if (retries += 1) < 2
      end
    end
  end
end
