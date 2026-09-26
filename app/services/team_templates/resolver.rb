# frozen_string_literal: true

module TeamTemplates
  # Resolves the template content to prefill: the team's custom record when
  # one exists, otherwise the system template for the locale. team may be nil
  # (personal repos), which always yields the system template. Custom records
  # are not cached — each lookup is a single-row query on a unique index.
  class Resolver
    def initialize(team, locale: I18n.locale)
      @team   = team
      @locale = locale
    end

    def content(kind, ticket_type: nil)
      custom = @team&.team_templates&.find_by(kind:, ticket_type_id: ticket_type&.id)
      custom ? custom.content : system_content(kind, ticket_type)
    end

    # Bulk variant for the ticket form: { type_name => content } in one query.
    def ticket_contents(ticket_types)
      custom = if @team
                 @team.team_templates.where(kind: TeamTemplate::KIND_TICKET, ticket_type_id: ticket_types.map(&:id))
                      .pluck(:ticket_type_id, :content).to_h
               else
                 {}
               end

      ticket_types.to_h do |type|
        [ type.type_name, custom.fetch(type.id) { system_content(TeamTemplate::KIND_TICKET, type) } ]
      end
    end

    def system_content(kind, ticket_type = nil)
      SystemTemplates.fetch(kind, type_name: ticket_type&.type_name, locale: @locale)
    end
  end
end
