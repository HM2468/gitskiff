# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_view_settings
#
#  id              :bigint           not null, primary key
#  ticket_view_id  :integer          not null
#  user_id         :integer          not null
#  team_id         :integer          not null
#  hidden          :boolean          default(false), not null
#  sort            :integer          default(0), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#
class TicketViewSetting < ActiveRecord::Base
  belongs_to :ticket_view
  belongs_to :user

  def self.my_settings(team, user, ticket_type_category = 0)
    joins(:ticket_view)
      .where(team_id: team.id, user_id: user.id)
      .where(ticket_views: { ticket_type_category: })
  end
end
