# frozen_string_literal: true

# Ticket summary shared by the Web and the API lists. The `detail` trait adds
# the description, priority, type, labels, collaborators, sprint and dynamic
# field values (preload labels, collaborators, sprint, ticket_field_values and
# ticket_type: [:ticket_fields, :ticket_priorities]).
class TicketSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :created_at, :updated_at
  # Priority is stored as the TicketPriority#level of the type's priority set
  attribute(:ticket_type_id) { |o| o.field_set_id }
  attributes :state_id, :parent_id
  attribute(:priority_level) { |o| o.priority_id }
  attribute(:title)       { |o| o.title }
  attribute(:ident)       { |o| o.ident }
  attribute(:state)       { |o| o.ticket_state&.display_title }
  attribute(:state_icon)  { |o| o.ticket_state&.icon }
  attribute(:state_color) { |o| o.ticket_state&.color }
  attribute(:comment_count) { |o| o.comment_count }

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

  trait :detail do
    attributes :team_id, :root_id, :depth, :source
    attribute(:description) { |o| o.description }

    attribute(:html_url) do |o|
      o.repo_id.to_i.positive? && o.repo ? repo_html_url(o.repo, "/issues/#{o.id}") : html_url("/#{o.team&.path}/tickets/#{o.id}")
    end

    attribute :priority do |o|
      priority = o.ticket_type&.ticket_priorities&.find { |p| p.level == o.priority_id }
      priority && { level: priority.level, name: priority.display_name, color: priority.color }
    end

    attribute(:ticket_type) { |o| o.ticket_type && TicketTypeSerializer.new(o.ticket_type).to_h }
    attribute(:labels)        { |o| LabelSerializer.new(o.labels).to_h }
    attribute(:collaborators) { |o| o.collaborators.map { |u| UserSerializer.represent(u) } }

    attribute :sprint do |o|
      sprint = o.sprint
      sprint && { id: sprint.id, title: sprint.title, status: sprint.status }
    end

    # Dynamic field values keyed by field_key; title / description are the
    # top-level attributes above.
    attribute :field_values do |o|
      core_keys = [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ]
      o.ticket_field_values.each_with_object({}) do |fv, h|
        field = fv.ticket_field
        next if field.nil? || core_keys.include?(field.field_key)

        h[field.field_key] = TicketFieldValueSerializer.new(fv).to_h
      end
    end
  end
end
