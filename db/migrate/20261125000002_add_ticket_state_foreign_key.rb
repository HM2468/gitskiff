# frozen_string_literal: true

class AddTicketStateForeignKey < ActiveRecord::Migration[8.1]
  def change
    add_foreign_key :tickets, :ticket_states, column: :state_id
  end
end
