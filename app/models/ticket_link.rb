class TicketLink < ActiveRecord::Base
  NORMAL = 'normal'
  REF_TYPE = [NORMAL].freeze

  attr_accessor :updated_by_id, :updated_through_object

  belongs_to :ticket,        class_name: 'Ticket', foreign_key: :ticket_id
  belongs_to :target_ticket, class_name: 'Ticket', foreign_key: :target_id

  validates :ref_type, inclusion: { in: REF_TYPE }

  after_create  -> { create_operate_log(:create) }
  after_destroy -> { create_operate_log(:destroy) }
  after_update  -> { create_operate_log(:update) }

  def create_operate_log(action)
    t = target_ticket || Ticket.find_by_id(target_id)
    return if t.blank?

    action_map = { create: :link_ticket, destroy: :unlink_ticket, update: :chlink_ticket }
    state_type_name = action_map[action.to_sym]
    return if state_type_name.blank?

    log_params = {
      user_id:          updated_by_id || author_id,
      state_type:       TicketOperateLog::STATE_TYPE[state_type_name],
      after_change_id:  t.id,
      after_change_value: { link_ticket_title: t.title, ref_type: 'NORMAL' }.to_json,
      change_type: 'Ticket'
    }

    if updated_through_object.present?
      log_params.merge!(
        through_type:  updated_through_object.class.name,
        through_id:    updated_through_object.id,
        through_value: updated_through_object.title
      )
    end

    source = Ticket.find_by_id(ticket_id)
    if source.blank?
      log_params[:target_id]   = ticket_id
      log_params[:target_type] = 'Ticket'
      OperateLog.create(log_params)
    else
      source.operate_logs.create(log_params)
    end
  end
end
