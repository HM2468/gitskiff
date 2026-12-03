# frozen_string_literal: true

module Tickets
  class CreateService < Service::TeamBase
    include PersonalRepoSupport

    TICKET_ATTRS = %i[
      title description field_set_id state_id priority_id assignee_id
      parent_id repo_id label_ids collaborator_ids sprint_id
    ].freeze

    # The ticket type (field_set_id) is the primary parameter: it determines
    # which dynamic fields exist, which are required, their defaults/options.
    # Everything else in the create flow hangs off the resolved type.
    def call
      return error('You do not have permission to create tickets', http_status: 403) unless can_create?
      return error('Title cannot be blank', http_status: 422) if ticket_params[:title].blank?
      return error('Ticket type is required', http_status: 422) if ticket_params[:field_set_id].blank?

      field_set = find_field_set
      return error('Invalid ticket type', http_status: 422) unless field_set
      if field_set.type_name == TicketType::TICKET_TYPE_REPO_ISSUE && ticket_params[:repo_id].to_i <= 0
        return error('Repo issues must belong to a repository', http_status: 422)
      end

      state_error = validate_state!(field_set)
      return state_error if state_error

      sprint_error = validate_sprint!
      return sprint_error if sprint_error

      depth_error = validate_parent_depth!
      return depth_error if depth_error

      # Explicit params first, then field defaults, then parent schedule
      # inheritance (each layer only fills fields the previous one missed).
      field_values = field_value_params
      field_values += default_field_values(field_set, field_values)
      field_values += inherited_schedule_values(field_set, field_values)

      validate_field_values!(field_values)

      ticket = nil
      ActiveRecord::Base.transaction do
        ticket = ticket_scope.new(ticket_params)
        ticket.author = current_user
        ticket.updated_by = current_user
        # tickets.state_id has a DB default of 1 (a global template row);
        # always resolve the initial state from the field set's own state set.
        ticket.state_id = ticket_params[:state_id].presence&.to_i || field_set.first_not_started_state_id
        ticket.save!

        ::Tickets::CustomizeService.new(ticket, field_values, team).create_extra
        # The sprint sync is the final word over any generated deadline value
        # and rule-4 start clearing must see the final start values.
        ticket.sync_sprint_deadline!
      end

      success(payload: { ticket: })
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence.presence || e.message)
    rescue TicketFields::FieldCommonError => e
      error(e.message)
    end

    private

    # Returns a ServiceResponse when the requested state is invalid, nil otherwise.
    def validate_state!(field_set)
      state_id = ticket_params[:state_id].presence&.to_i
      return unless state_id

      unless field_set.ticket_state_set.ticket_states.exists?(id: state_id)
        error('Invalid ticket state', http_status: 422)
      end
    end

    # Same rule as Tickets::UpdateService: only non-completed sprints of this
    # team are assignable.
    def validate_sprint!
      sprint_id = ticket_params[:sprint_id].presence
      return unless sprint_id

      unless sprint_scope.where.not(status: 'completed').exists?(id: sprint_id.to_i)
        error('Invalid sprint', http_status: 422)
      end
    end

    # Repo issues and team tickets bound to a repository need Repo Developer
    # on it (RepoConcerns::Issue), a team ticket without a repository the
    # team's create-ticket bit. A repo_id outside the team creates nothing.
    def can_create?
      return can?(current_user, :create_ticket, personal_repo) if personal_repo?

      repo_id = ticket_params[:repo_id].to_i
      return can?(current_user, :create_ticket, team) if repo_id <= 0

      repo = team.repos.find_by(id: repo_id)
      repo.present? && can?(current_user, :create_ticket, repo)
    end

    # Returns a ServiceResponse when parent_id points at a ticket already at
    # Ticket::MAX_DEPTH (no room for a child, which would land at MAX_DEPTH + 1),
    # nil otherwise. Frontend already hides "New sub-ticket" past this depth,
    # but that's just UI — this is the actual guard.
    def validate_parent_depth!
      parent_id = ticket_params[:parent_id].to_i
      return if parent_id <= 0

      parent = ticket_scope.find_by(id: parent_id)
      return error('Parent ticket not found', http_status: 422) if parent.blank?
      error('Maximum ticket nesting depth reached', http_status: 422) if parent.depth >= Ticket::MAX_DEPTH
    end

    def find_field_set
      id = ticket_params[:field_set_id].presence&.to_i
      return if id.blank?

      ticket_type_scope.find_by(id:)
    end

    # Fields with a configured default_value that the caller did not provide.
    def default_field_values(field_set, provided)
      provided_ids = provided.map { |fv| fv[:field_id].to_i }

      field_set.ticket_fields.where.not(default_value: [ nil, '' ]).map do |field|
        next if provided_ids.include?(field.id)

        # generated: internal value — the CustomizeService sprint-deadline
        # guard drops it instead of rejecting the save
        { field_id: field.id, value: field.default_value, generated: true }
      end.compact
    end

    # Reimplements the old Ticket#auto_schedule_from_parent on top of dynamic
    # field values: a child ticket without its own schedule inherits the
    # parent's deadline (clamped to end-of-day when the parent is overdue).
    def inherited_schedule_values(field_set, provided)
      parent_id = ticket_params[:parent_id].to_i
      return [] if parent_id <= 0

      parent = ticket_scope.active.find_by(id: parent_id)
      return [] if parent.blank?

      fields = field_set.ticket_fields.index_by(&:field_key)
      deadline_field  = fields['cf_deadline']
      plan_start_field = fields['cf_plan_started_at']
      return [] if deadline_field.blank? || plan_start_field.blank?

      provided_ids = provided.map { |fv| fv[:field_id].to_i }
      return [] if provided_ids.include?(deadline_field.id) || provided_ids.include?(plan_start_field.id)

      parent_deadline = parent.field_value_for('cf_deadline')&.value_dt
      return [] if parent_deadline.blank?

      # Calendar days (LocalDay): today is the creator's local date
      today     = LocalDay.day_range(LocalDay.today(LocalDay.zone(params[:time_zone])))
      effective = parent_deadline < today.begin ? today.end : parent_deadline
      [
        { field_id: plan_start_field.id, value: today.begin, generated: true },
        { field_id: deadline_field.id,  value: effective, generated: true }
      ]
    end

    def validate_field_values!(field_values)
      ::TicketFields::ValidateService.new(
        field_set_id: ticket_params[:field_set_id],
        ticket_field_values: field_values,
        # Create mode: every field of the type is checked (required fields
        # must be satisfied, not just the ones the caller happened to send).
        require_all_fields: true,
        validate_values: params[:validate_values] != false
      ).validate!
    end

    def field_value_params
      params[:ticket_field_values].presence || []
    end

    def ticket_params
      (params[:ticket] || {}).slice(*TICKET_ATTRS)
    end
  end
end
