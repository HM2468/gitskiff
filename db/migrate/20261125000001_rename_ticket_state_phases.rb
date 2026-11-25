# frozen_string_literal: true

# A ticket phase has one name everywhere — value, i18n key and English label:
# not_started / progressing / resolved / rejected. Renames the two values
# that differed (open -> not_started, closed -> resolved) and the column
# default; progressing and rejected keep their values.
class RenameTicketStatePhases < ActiveRecord::Migration[8.1]
  RENAMES = { 'open' => 'not_started', 'closed' => 'resolved' }.freeze

  def up
    RENAMES.each { |from, to| execute "UPDATE ticket_states SET phase = '#{to}' WHERE phase = '#{from}'" }
    change_column_default :ticket_states, :phase, from: 'open', to: 'not_started'
  end

  def down
    RENAMES.each { |from, to| execute "UPDATE ticket_states SET phase = '#{from}' WHERE phase = '#{to}'" }
    change_column_default :ticket_states, :phase, from: 'not_started', to: 'open'
  end
end
