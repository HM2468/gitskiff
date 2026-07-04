# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_view_settings
#
#  id             :bigint(8)        not null, primary key
#  hidden         :boolean          default(FALSE), not null
#  sort           :integer          default(0), not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  team_id        :integer          not null
#  ticket_view_id :integer          not null
#  user_id        :integer          not null
#
# Indexes
#
#  idx_ticket_view_setting_user_team  (user_id,team_id)
#  idx_ticket_view_setting_view       (ticket_view_id)
#
class TicketViewSetting < ActiveRecord::Base
  belongs_to :ticket_view
  belongs_to :user

  def self.my_settings(team, user, type_category = 0)
    joins(:ticket_view)
      .where(team_id: team.id, user_id: user.id)
      .where(ticket_views: { type_category: })
  end
end
