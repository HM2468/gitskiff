# == Schema Information
#
# Table name: ticket_collections
#
#  id         :integer          not null, primary key
#  created_at :datetime
#  updated_at :datetime
#  ticket_id   :integer          default(0)
#  user_id    :integer          default(0)
#
# Indexes
#
#  index_ticket_collections_on_ticket_id_and_user_id  (ticket_id,user_id) UNIQUE
#  index_ticket_collections_on_user_id               (user_id)
#

class TicketCollection < ActiveRecord::Base
  belongs_to :ticket
  belongs_to :user
end
