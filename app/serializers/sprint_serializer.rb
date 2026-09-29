# frozen_string_literal: true

# :detail adds ticket counts (two COUNT queries); keep it off lists.
class SprintSerializer
  include Alba::Resource

  attributes :id, :title, :description, :status, :start_date, :end_date,
             :started_at, :completed_at, :created_at, :updated_at

  trait :detail do
    attribute(:ticket_count) { |o| o.total_count }
    attribute(:completed_ticket_count) { |o| o.completed_count }
  end
end
