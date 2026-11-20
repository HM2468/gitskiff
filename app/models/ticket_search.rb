# frozen_string_literal: true

class TicketSearch < ActiveRecord::Base
  self.primary_key = :ticket_id

  belongs_to :ticket
  attr_readonly :document
end
