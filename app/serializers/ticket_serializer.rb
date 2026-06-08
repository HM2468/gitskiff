# frozen_string_literal: true

class TicketSerializer
  include Alba::Resource

  attributes :id, :created_at, :updated_at
  attribute(:title)       { |o| o.title }
  attribute(:ident)       { |o| o.ident }
  attribute(:state)       { |o| o.ticket_state&.title }
  attribute(:state_icon)  { |o| o.ticket_state&.icon }
  attribute(:state_color) { |o| o.ticket_state&.color }
  attribute(:notes_count) { |o| o.notes_count }
  attribute(:top_level)   { |o| o.field_values.joins(:field).find_by(fields: { field_key: 'cf_top_level' })&.value_bool ? 1 : 0 }

  attribute :author do |o|
    author = o.author
    next nil unless author

    {
      id: author.id,
      username: author.username,
      name: author.name,
      avatar_url: author.avatar_url,
      href: "/#{author.username}"
    }
  end

  attribute :assignee do |o|
    assignee = o.assignee
    next nil unless assignee

    {
      id: assignee.id,
      username: assignee.username,
      name: assignee.name,
      avatar_url: assignee.avatar_url,
      href: "/#{assignee.username}"
    }
  end

  attribute :repo do |o|
    repo = o.repo
    next nil unless repo

    {
      id: repo.id,
      name: repo.name,
      path: repo.path_with_namespace,
      full_path: "/#{repo.path_with_namespace}"
    }
  end
end
