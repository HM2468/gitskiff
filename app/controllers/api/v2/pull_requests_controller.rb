# frozen_string_literal: true

# Repo pull requests: list, detail, commits and changed files, plus create
# and update. Writes reuse the Web services (CreateService / UpdateService /
# ToggleDraftService / ReopenService) and the same permission rules: opening
# a PR needs write_pull_request on the repo, editing needs can?(:update) (PR
# author or repo admin). Merging stays Web-only.
class Api::V2::PullRequestsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'
  requires_scope 'pull_request:write', only: %i[create update]

  STATES = %w[open closed merged all].freeze
  SORTS  = { 'created' => nil, 'updated' => 'latest_updated' }.freeze
  DIRECTIONS = %w[asc desc].freeze
  # Values PATCH accepts for `state`: close or reopen the pull request
  WRITE_STATES = %w[open closed].freeze
  WRITE_FIELDS = %i[title body target_branch].freeze
  WRITE_FLAGS  = %i[draft prune_branch close_related_ticket].freeze

  before_action :load_pull_request, except: %i[index create]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls
  def index
    return unless valid_list_params?

    pull_requests = ::Repos::PullRequests::ListService.new(current_user, list_params).call(repo: @repo)
    render_collection(pull_requests.includes(:author, :labels, repo: :namespace), as: :pull_request)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid
  def show
    render_detail
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls
  def create
    return render_error(I18n.t('repos.feature_disabled.pull_requests'), :forbidden) unless @repo.pr_enabled?
    return unless authorize_repo!(:write_pull_request)
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?
    if params[:source_branch].blank?
      return validation_failed('source_branch is required', { source_branch: [ 'is missing' ] })
    end
    return unless (attrs = write_attrs)

    attrs[:source_branch] = params[:source_branch].to_s
    attrs[:target_branch] = attrs[:target_branch].presence || @repo.default_branch
    @pull_request = ::Repos::PullRequests::CreateService.new(@repo, current_user, attrs).call
    return validation_failed(plain_message(@pull_request.errors.full_messages.to_sentence)) unless @pull_request.persisted?

    render_detail(location: api_v2_repo_pull_url(params[:namespace_path], params[:repo_path], @pull_request.iid))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid
  # Merged pull requests only take title / body / label changes (UpdateService)
  def update
    return forbidden unless can?(current_user, :update, @pull_request)
    return validation_failed('title cannot be blank', { title: [ 'is blank' ] }) if params.key?(:title) && params[:title].blank?
    return invalid_enum(:state, WRITE_STATES) if params.key?(:state) && !WRITE_STATES.include?(params[:state])
    return unless (attrs = write_attrs)

    draft = attrs.delete(:draft)
    if !draft.nil? && draft != @pull_request.draft? && !@pull_request.opened?
      return validation_failed('draft can only be changed on an open pull request', { draft: [ 'is invalid' ] })
    end

    # Merged pull requests keep the links they were merged with (UpdateService
    # ignores the list); a list that would change them answers 422
    if @pull_request.merged? && attrs.key?(:related_ticket_ids) && !same_ticket_set?(attrs[:related_ticket_ids])
      return validation_failed('related_ticket_ids cannot be changed on a merged pull request',
                               { related_ticket_ids: [ 'is invalid' ] })
    end

    resp = ::Repos::PullRequests::UpdateService.new(@repo, current_user, attrs).call(@pull_request)
    return render_service_error(resp) unless resp.success?

    if !draft.nil? && draft != @pull_request.draft?
      ::Repos::PullRequests::ToggleDraftService.new(@repo, current_user, {}, @pull_request).call(draft:)
    end
    return unless change_state(params[:state])

    @pull_request.reload
    render_detail
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/commits
  def commits
    render_collection(@pull_request.commits.to_a, as: :commit)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/files
  def files
    return render_page([]) unless @pull_request.valid_diffs?

    render_collection(@pull_request.diffs.diff_files.to_a, as: :diff_file)
  end

  private

  # Detail body for show / create (201 + Location) / update
  def render_detail(location: nil)
    @pull_request.check_mergeability
    ActiveRecord::Associations::Preloader.new(
      records: [ @pull_request ],
      associations: [ :pr_info, :labels, { pr_reviewers: :user, merged_log: :user },
                      { related_tickets: [ { repo: :namespace }, :ticket_state, :team ] } ]
    ).call
    return render_resource(@pull_request, as: :pull_request, with_traits: :detail) unless location

    render_created(@pull_request, as: :pull_request, with_traits: :detail, location:)
  end

  # Renders 422 for the first invalid enum param
  def valid_list_params?
    { state: STATES, sort: SORTS.keys, direction: DIRECTIONS }.each do |name, values|
      next if params[name].blank? || values.include?(params[name])

      invalid_enum(name, values)
      return false
    end
    true
  end

  # Maps API query params onto ListService's filter options. Unknown author /
  # reviewer usernames match nothing rather than being ignored.
  def list_params
    state = params[:state].presence || 'open'
    {
      state:          (state unless state == 'all'),
      author_id:      params[:author].presence && user_id_for(params[:author]),
      reviewer_id:    params[:reviewer].presence && user_id_for(params[:reviewer]),
      label_name:     params[:label].presence,
      search:         params[:search].presence,
      sort:           SORTS[params[:sort]],
      sort_direction: params[:direction].presence || 'desc'
    }.compact
  end

  def user_id_for(username)
    User.find_by(username:)&.id || 0
  end

  # Create / update attributes in the shape the PR services take (reviewer
  # ids comma-separated). Reviewers must be users the repo can assign, labels
  # must belong to the repo's team (personal repos have no PR labels), and
  # linked tickets must be ones the user may link from this repository.
  # Renders 422 and returns nil for invalid input.
  def write_attrs
    attrs = params.permit(*WRITE_FIELDS).to_h.symbolize_keys
    WRITE_FLAGS.each { |flag| attrs[flag] = ActiveModel::Type::Boolean.new.cast(params[flag]) if params.key?(flag) }

    reviewer_ids = id_list_param(:reviewer_ids)
    unless reviewer_ids.nil?
      return invalid_ids(:reviewer_ids) if reviewer_ids == :invalid || (reviewer_ids - @repo.can_assignee_users.map(&:id)).any?

      attrs[:reviewer_ids] = reviewer_ids.join(',')
    end

    label_ids = id_list_param(:label_ids)
    unless label_ids.nil?
      return invalid_ids(:label_ids) if label_ids == :invalid || label_ids.size != team_label_count(label_ids)

      attrs[:label_ids] = label_ids
    end

    ticket_ids = id_list_param(:related_ticket_ids)
    unless ticket_ids.nil?
      return invalid_ids(:related_ticket_ids) if ticket_ids == :invalid || (ticket_ids - linkable_ticket_ids(ticket_ids)).any?

      attrs[:related_ticket_ids] = ticket_ids
    end
    attrs
  end

  # The given ticket ids the user may keep or add as links of this pull
  # request: the repository's linkable tickets (its active tickets bound to
  # it, team tickets and repo issues alike) plus the linked tickets the user
  # already sees — one that moved to another repository stays removable. An
  # unknown or private id is left out, so the caller answers 422 without
  # leaking its existence.
  def linkable_ticket_ids(ids)
    allowed = PullRequest.linkable_tickets_for(@repo, current_user).where(id: ids).pluck(:id)
    allowed |= @pull_request.readable_related_tickets(current_user).map(&:id) if @pull_request
    allowed
  end

  # Whether the ids are exactly the linked tickets the user sees
  def same_ticket_set?(ids)
    ids.sort == @pull_request.readable_related_tickets(current_user).map(&:id).sort
  end

  # Integer id array from the body: nil when absent, :invalid when malformed
  def id_list_param(name)
    return unless params.key?(name)

    values = params[name].nil? ? [] : params[name]
    return :invalid unless values.is_a?(Array) && values.all? { |v| v.to_s.match?(Gitskiff::Regex::ONLY_DIGITS) }

    values.map(&:to_i).uniq
  end

  def team_label_count(ids)
    return 0 if ids.empty? || !@repo.team_scoped?

    @repo.team.labels.where(id: ids).count
  end

  def invalid_ids(name)
    validation_failed("#{name} contains unknown ids", { name => [ 'is invalid' ] })
    nil
  end

  # Closes / reopens like the Web close and reopen actions; false after rendering 422
  def change_state(state)
    case state
    when 'closed'
      return true if @pull_request.closed?

      @pull_request.updated_by_id = current_user.id
      return true if @pull_request.may_close? && @pull_request.close!

      validation_failed(I18n.t('repos.pull_requests.errors.merge_already_done'), { state: [ 'is invalid' ] })
    when 'open'
      return true if @pull_request.opened?

      resp = ::Repos::PullRequests::ReopenService.new(@repo, current_user, {}, @pull_request).call
      return true if resp.success?

      validation_failed(plain_message(resp.message), { state: [ 'is invalid' ] })
    else
      return true
    end
    false
  end

  # Service messages may embed Web links (e.g. the duplicate-PR error)
  def plain_message(message)
    ActionController::Base.helpers.strip_tags(message.to_s)
  end
end
