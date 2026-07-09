# frozen_string_literal: true

module PullRequestLabels
  extend ActiveSupport::Concern

  def labels
    LabelPullRequestRef.labels_with_cache(self)
  end

  private

  def sync_label_ids
    new_label_ids = label_ids.map(&:to_i).uniq
    old_label_ids = label_pull_request_refs.pluck(:label_id)

    insert_ids = new_label_ids - old_label_ids
    delete_ids = old_label_ids - new_label_ids

    LabelPullRequestRef.transaction do
      if delete_ids.present?
        label_pull_request_refs.where(label_id: delete_ids).each do |ref|
          ref.updated_by = updated_by
          ref.destroy
        end
      end

      if insert_ids.present?
        label_scope = team_scoped? ? team : repo
        insert_ids = insert_ids & label_scope.labels.pluck(:id)
        insert_ids.each { |lid| label_pull_request_refs.create(updated_by:, label_id: lid) }
      end
    end

    if persisted? && opened? && (delete_ids.present? || insert_ids.present?)
      self.stale_label_ids = old_label_ids
      EventBus.publish('pull_request.label_updated', actor: updated_by, subject: self, team:)
    end
  end

  def sync_label_names
    LabelPullRequestRef.transaction do
      new_names = label_names.map(&:to_s).uniq - [ '' ]
      old_names = labels.collect(&:name)

      add_names     = new_names - old_names
      remove_names  = old_names - new_names

      if remove_names.present?
        label_pull_request_refs.joins(:label).where(labels: { name: remove_names }).readonly(false).each do |ref|
          ref.updated_by = updated_by
          ref.destroy
        end
      end

      if add_names.present?
        label_scope = team_scoped? ? team : repo
        add_names.each do |name|
          lbl = label_scope.labels.find_or_create_by(name:)
          label_pull_request_refs.create(updated_by:, label_id: lbl.id)
        end
      end
    end
  end
end
