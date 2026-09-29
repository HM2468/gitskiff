# frozen_string_literal: true

# Repo issues: team tickets of the `repo_issue` type bound to one repo, looked
# up by ident. Same rules and services as the Web RepoIssuesController: the
# repo must belong to a team with issues enabled (404 otherwise), the list
# needs team ticket access (403) and each issue can?(:read_ticket) (404).
# Writes reuse Tickets::CreateService / UpdateService / DestroyService; delete
# is permanent (repo issues have no recycle bin). On top of the Web
# permissions, the API only lets the author update or delete an issue.
class Api::V2::Repos::IssuesController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::Repos::IssueScoped

  requires_scope 'ticket:read'
  requires_scope 'ticket:write', only: %i[create update destroy]

  LIST_FILTERS = %i[assignee_id priority state_id q page per_page].freeze
  # Structural fields: exposed as the top-level title / description
  CORE_FIELD_KEYS = [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ].freeze

  # Body errors collected before calling the ticket services
  class InvalidParams < StandardError
    attr_reader :details

    def initialize(details)
      @details = details
      super('Invalid parameters')
    end
  end

  rescue_from InvalidParams, with: ->(e) { validation_failed(e.message, e.details) }

  before_action :load_issue_team
  before_action :load_issue, only: %i[show update destroy children]
  before_action :authorize_author!, only: %i[update destroy]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues
  def index
    list_params = params.permit(*LIST_FILTERS).to_h.merge(repo_id: @repo.id)
    tickets = Tickets::DashboardListService.new(@team, current_user, list_params).call
    render_collection(tickets.includes(*Api::V2::Teams::TicketsController::LIST_INCLUDES), as: :ticket)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  def show
    render_resource(@issue, as: :ticket, with_traits: :detail)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/children
  def children
    tickets = Tickets::ChildrenListService.new(@team, current_user, { parent_id: @issue.id }).call
    render_collection(tickets.where(repo_id: @repo.id).includes(*Api::V2::Teams::TicketsController::LIST_INCLUDES),
                      as: :ticket)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/issues
  def create
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?

    type = issue_type
    attrs = ticket_attrs(type).merge(field_set_id: type&.id, repo_id: @repo.id)
    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: attrs, ticket_field_values: field_value_params(type), validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    issue = find_issue(resp.payload[:ticket].ident)
    render_created(issue, as: :ticket, with_traits: :detail,
                          location: api_v2_repo_issue_url(params[:namespace_path], params[:repo_path], issue.ident))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  def update
    if params.key?(:title) && params[:title].blank?
      return validation_failed('title cannot be blank', { title: [ 'is blank' ] })
    end

    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @issue.id,
      ticket: ticket_attrs(@issue.ticket_type),
      ticket_field_values: field_value_params(@issue.ticket_type),
      validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    render_resource(find_issue(@issue.ident), as: :ticket, with_traits: :detail)
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  # Permanent, sub-issues included (same as the Web delete); refused while a
  # sub-issue at any depth has another author
  def destroy
    if Ticket.where(id: @issue.descendant_ids).where.not(author_id: current_user.id).exists?
      return render_error('The issue has sub-issues created by other users', :forbidden)
    end

    resp = Tickets::DestroyService.new(@team, current_user, { id: @issue.id, hard: true, skip_recycle_bin: true }).call
    return render_service_error(resp) unless resp.success?

    head :no_content
  end

  private

  def authorize_author!
    render_error('Only the author can modify this issue', :forbidden) unless @issue.author_id == current_user.id
  end

  def issue_type
    @issue_type ||= TicketType.for_team(@team).find_by(type_name: TicketType::TICKET_TYPE_REPO_ISSUE)
  end

  # Only the keys present in the body, mapped onto the ticket service params.
  # priority_level is the TicketPriority#level stored in tickets.priority_id;
  # a null assignee_id unassigns (0), a null sprint_id clears the sprint.
  def ticket_attrs(type)
    errors = {}
    attrs = params.permit(:title, :description, :state_id, :sprint_id, collaborator_ids: []).to_h
    attrs['collaborator_ids'] = [] if params.key?(:collaborator_ids) && params[:collaborator_ids].nil?
    attrs['assignee_id'] = params[:assignee_id].presence || 0 if params.key?(:assignee_id)
    attrs['sprint_id'] = nil if params.key?(:sprint_id) && params[:sprint_id].nil?

    if params.key?(:priority_level)
      level = params[:priority_level]
      if level.nil? || type&.ticket_priorities&.exists?(level: level.to_i)
        attrs['priority_id'] = level.to_i
      else
        errors[:priority_level] = [ 'is invalid' ]
      end
    end

    # Sub-issues may only hang under an issue of the same repo (create only)
    if action_name == 'create' && params[:parent_ident].present?
      parent = @repo.issues.active.find_by(ident: params[:parent_ident])
      parent ? attrs['parent_id'] = parent.id : errors[:parent_ident] = [ 'is invalid' ]
    end

    raise InvalidParams, errors if errors.any?

    attrs.symbolize_keys
  end

  # field_values: { "<api_key>": value } => [{ field_id:, value: }]. Each value
  # is checked on its own first (TicketFields::ValidateService) so errors are
  # keyed by field; null clears a value.
  def field_value_params(type)
    raw = params[:field_values]
    return [] if raw.nil?
    raise InvalidParams, { field_values: [ 'must be an object' ] } unless raw.respond_to?(:to_unsafe_h)

    fields = type ? type.ticket_fields.where.not(field_key: CORE_FIELD_KEYS).index_by(&:api_key) : {}
    errors = {}
    values = raw.to_unsafe_h.filter_map do |key, value|
      field = fields[key]
      next errors["field_values.#{key}"] = [ 'is unknown' ] unless field

      # false would read as blank (and clear the value) further down
      fv = { field_id: field.id, value: value == false ? 'false' : value }
      validate_field_value(field, fv, errors)
      fv
    end
    raise InvalidParams, errors if errors.any?

    values
  end

  def validate_field_value(field, fv, errors)
    TicketFields::ValidateService.new(field_set_id: field.ticket_field_set_id, ticket_field_values: [ fv ],
                                      validate_values: true).validate!
  rescue TicketFields::FieldCommonError => e
    errors["field_values.#{field.api_key}"] = [ e.message ]
  end
end
