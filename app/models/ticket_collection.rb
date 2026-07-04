# == Schema Information
#
# Table name: ticket_collections
#
#  id         :integer          not null, primary key
#  created_at :datetime
#  updated_at :datetime
#  ticket_id  :integer          default(0)
#  user_id    :integer          default(0)
#
# Indexes
#
#  idx_ticket_collect_user        (user_id)
#  uq_ticket_collect_ticket_user  (ticket_id,user_id) UNIQUE
#

class TicketCollection < ActiveRecord::Base
  belongs_to :ticket
  belongs_to :user
end
