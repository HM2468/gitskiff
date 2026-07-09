# frozen_string_literal: true

module TicketLabelSync
  extend ActiveSupport::Concern

  private

  def sync_label_ids
    LabelTicketRef.transaction do
      new_ids = label_ids.map(&:to_i).uniq
      old_ids = label_ticket_refs.pluck(:label_id)

      remove_ids = old_ids - new_ids
      add_ids    = new_ids - old_ids

      if remove_ids.present?
        label_ticket_refs.where(label_id: remove_ids).each do |ref|
          ref.updated_by              = updated_by
          ref.updated_through_object  = updated_through_object
          ref.skip_operate_log        = skip_notify
          ref.destroy
        end
      end

      if add_ids.present?
        owner = team_scoped? ? team : repo
        add_ids = add_ids & owner.labels.pluck(:id)
        add_ids.each do |lid|
          label_ticket_refs.create(
            updated_by:,
            label_id: lid,
            updated_through_object:,
            skip_operate_log: skip_notify
          )
        end
      end
    end
  end

  def sync_label_names
    LabelTicketRef.transaction do
      new_names = label_names.map(&:to_s).uniq
      old_names = labels.map(&:name)

      remove_names = old_names - new_names
      add_names    = new_names - old_names

      if remove_names.present?
        label_ticket_refs.joins(:label).where(labels: { name: remove_names }).readonly(false).each do |ref|
          ref.updated_by             = updated_by
          ref.updated_through_object = updated_through_object
          ref.destroy
        end
      end

      if add_names.present?
        owner = team_scoped? ? team : repo
        add_names.each do |name|
          lbl = owner.labels.find_or_create_by(name:)
          label_ticket_refs.create(updated_by:, label_id: lbl.id, updated_through_object:)
        end
      end
    end
  end
end
