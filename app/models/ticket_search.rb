# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_searches
#
#  body              :text             default(""), not null
#  document          :tsvector
#  source_updated_at :datetime         not null
#  title             :string(191)      default(""), not null
#  updated_at        :datetime         not null
#  team_id           :integer          not null
#  ticket_id         :integer          not null, primary key
#
# Indexes
#
#  index_ticket_searches_on_document  (document) USING gin
#  index_ticket_searches_on_team_id   (team_id)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_id => tickets.id) ON DELETE => cascade
#
class TicketSearch < ActiveRecord::Base
  self.primary_key = :ticket_id

  belongs_to :ticket
  attr_readonly :document
end
