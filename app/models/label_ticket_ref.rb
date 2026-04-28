# == Schema Information
#
# Table name: label_ticket_refs(Ticket - label mappings)
#
#  id         :integer          not null, primary key
#  created_at :datetime
#  updated_at :datetime
#  ticket_id   :integer          not null
#  label_id   :integer          not null
#

class LabelTicketRef < ActiveRecord::Base
  include ReadonlyTicket

  attr_accessor :updated_by, :updated_through_object, :skip_operate_log, :skip_automation_rule

  validates :label, presence: true
  validates :ticket, presence: true
  validate :validate_migrate_ticket_setting_state, on: :create

  belongs_to :label, touch: true
  belongs_to :ticket, touch: true

  after_create -> { create_operate_log(:add) }
  after_destroy -> { create_operate_log(:remove) }
  after_save :on_label_ticket_ref_save
  after_commit :on_label_ticket_ref_commit
  after_commit :expire_labels_cache
  after_commit :dispatch_automation_events

  def on_label_ticket_ref_save
    ticket.touch
  end

  def on_label_ticket_ref_commit
    target_ticket = ticket
    if target_ticket
      target_ticket.async_update_document
      if transaction_include_any_action?([ :create ]) || transaction_include_any_action?([ :destroy ])
        TicketChangeRecord.create(ticket_id: target_ticket.id, action: TicketChangeRecord::UPDATE_RECORD)
      end
    end
  end

  def create_operate_log(type)
    return if skip_operate_log
    return if ticket.blank?
    create_params = {
      state_type: TicketOperateLog::STATE_TYPE["#{type}_label".to_sym],
      after_change: label,
      after_change_value: label.name,
      user_id: updated_by.try(:id) || ticket.updated_by_id,
      through_type: (updated_through_object.present? ? updated_through_object.class.name : nil),
      through_id: updated_through_object&.id,
      through_value: updated_through_object&.title
    }
    create_params[:target_id] = self.ticket_id
    create_params[:target_type] = 'Ticket'
    OperateLog.create(create_params)
  end

  def expire_labels_cache
    LabelTicketRef.expire_labels_cache(ticket_id)
  end

  def validate_migrate_ticket_setting_state
    return if label.blank?
    migrating = MigrateTicketSetting.find_by(team_id: label.team_id, source_label_id: label.id, state: MigrateTicketSetting::MIGRATING)
    if migrating.present?
      Gitskiff::AppLogger.info "LabelTicketRef#validate_migrate_ticket_setting_state:team_id: #{label.team_id}, label_id: #{label.id}, migrate_ticket_setting_id: #{migrating.id}"
      errors.add(:base, 'This label is currently being migrated and cannot be added')
    end
  end

  def dispatch_automation_events
    return if skip_automation_rule
    return if ticket.blank?
    label_changes =
      if transaction_include_any_action?([ :create ])
        { label_action_kind: 'add', label_id: }
      elsif transaction_include_any_action?([ :destroy ])
        { label_action_kind: 'remove', label_id: }
      end

    if label_changes.present? && Gitskiff::SafeRequestStore.store[:current_user].present?
      dispatch_params = {
        team_id: ticket.team_id,
        trigger_user_id: Gitskiff::SafeRequestStore.store[:current_user].id,
        event_params: label_changes
      }
      Automation::EventDispatcher.call('updated_ticket_field', ticket, dispatch_params)
    end
  end

  private

  class << self
    def labels_cache_key(ticket_id)
      "ticket_#{ticket_id}_labels_cache_key"
    end

    def label_ids_cache(ticket)
      Rails.cache.fetch(labels_cache_key(ticket.id), expires_in: 1.day) do
        ticket.label_ticket_refs.map(&:label_id)
      end
    end

    def labels_with_cache(ticket)
      begin
        retries ||= 0
        Label.find(label_ids_cache(ticket))
      rescue ActiveRecord::RecordNotFound
        expire_labels_cache(ticket.id)
        retry if (retries += 1) < 2
      end
    end

    def expire_labels_cache(ticket_id)
      Rails.cache.delete(labels_cache_key(ticket_id))
    end
  end
end
