# frozen_string_literal: true

module Tickets
  # Provides everything the new-ticket page needs to render:
  # selectable types, the selected type's field definitions and the team
  # members for assignee / collaborator / user-field pickers.
  class FormMetaService < Service::TeamBase
    # Ticket type_names that carry a dedicated description template, plus the
    # `general` fallback used for any type without one (e.g. custom team types).
    TICKET_TEMPLATE_TYPES = [
      TicketType::TICKET_TYPE_ISSUE,
      TicketType::TICKET_TYPE_BUG,
      TicketType::TICKET_TYPE_FEATURE,
      TicketType::TICKET_TYPE_QUESTION,
      TicketType::TICKET_TYPE_CHORE,
      'general'
    ].freeze

    def call(field_set_id = nil)
      types = selectable_types
      selected = resolve_selected(types, field_set_id)

      {
        types: types.map { |t| type_payload(t) },
        selected_field_set_id: selected&.id,
        fields: selected ? field_payload(selected) : [],
        priorities: selected ? priority_payload(selected) : [],
        sprints: sprint_payload,
        members: member_payload,
        description_templates:
      }
    end

    private

    # Per-type default description content for the new-ticket form, keyed by
    # the ticket type_name. Sourced from templates/TICKET_<TYPE>.<locale>.md
    # and matched to the current request's I18n.locale (falls back to the
    # default locale's file per template). The `general` entry is the fallback
    # for types without a dedicated template (e.g. custom team types).
    def description_templates
      Rails.cache.fetch(CacheKey.ticket_template(I18n.locale), expires_in: 1.day) do
        TICKET_TEMPLATE_TYPES.index_with do |type_name|
          template = ticket_template_path(type_name, I18n.locale) ||
                     ticket_template_path(type_name, I18n.default_locale)
          template ? File.read(template) : ''
        end
      end
    end

    def ticket_template_path(type_name, locale)
      path = Rails.root.join('templates', "TICKET_#{type_name.upcase}.#{locale}.md")
      path.exist? ? path.to_s : nil
    end

    def selectable_types
      TicketType.for_team(team).where(visible: true).includes(:ticket_fields).order(:serial)
    end

    def resolve_selected(types, field_set_id)
      types.find { |t| t.id.to_s == field_set_id.to_s } ||
        types.find { |t| t.type_name == TicketType::TICKET_TYPE_ISSUE } ||
        types.first
    end

    def type_payload(type)
      {
        id: type.id,
        type_name: type.type_name,
        name: type.display_name,
        # Resolve the semantic icon key to the raw remix class so clients can
        # render <i class="..."> directly.
        icon: remix_icon_class(type.icon),
        color: type.color
      }
    end

    def remix_icon_class(icon)
      return nil if icon.blank?

      key = icon.to_s
      return key if key.start_with?('ri-')

      UiIconsHelper::REMIX_ICONS.fetch(key.to_sym, nil)
    end

    # cf_title / cf_description are rendered as dedicated inputs by the dialog,
    # not as dynamic fields.
    def field_payload(field_set)
      field_set.ticket_fields
               .reject { |f| [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ].include?(f.field_key) }
               .map { |f| field_hash(f) }
    end

    def field_hash(field)
      hash = {
        id: field.id,
        field_key: field.field_key,
        name: field.display_name,
        value_type: field.value_type,
        required: field.is_required?,
        placeholder: field.placeholder
      }
      hash[:options] = parse_options(field) if %w[enum multi_enum].include?(field.value_type)
      hash
    end

    def parse_options(field)
      parsed = field.options.present? ? (JSON.parse(field.options) rescue []) : []
      parsed.is_a?(Array) ? parsed.map { |opt| { id: opt['id'], value: opt['value'] } } : []
    end

    # tickets.priority_id stores the TicketPriority#level, not its row id.
    def priority_payload(field_set)
      field_set.ticket_priorities.order(:level).map do |priority|
        { level: priority.level, name: priority.display_name, color: priority.color }
      end
    end

    # Only non-completed sprints are assignable (completed data is frozen).
    def sprint_payload
      team.sprints.where.not(status: 'completed')
          .order(Arel.sql("status = 'active' DESC"), Arel.sql('start_date ASC NULLS LAST'))
          .map { |sprint| { id: sprint.id, title: sprint.title, status: sprint.status } }
    end

    def member_payload
      team.team_members.includes(:user).select(&:active?).filter_map do |member|
        user = member.user
        next unless user

        name = user.name.presence || user.username
        initial = name.to_s[0]&.upcase

        {
          id: user.id,
          name:,
          username: user.username,
          avatar_url: user.avatar_url,
          avatar_color: UiComponentsHelper::AVATAR_LETTER_COLORS[initial] || '#6B7280'
        }
      end
    end
  end
end
