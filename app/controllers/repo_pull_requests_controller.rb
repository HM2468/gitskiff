# frozen_string_literal: true

class RepoPullRequestsController < RepoResourceController
  before_action :authenticate_user!, except: %i[show]
  before_action :require_pr_enabled!, only: %i[new create]
  before_action :load_pull_request, only: %i[show update merge close reopen toggle_draft]

  # GET /:namespace/:repo_path/pull/new
  def new
    @base_branch    = params[:base]    || @repo.default_branch
    @compare_branch = params[:compare] || @repo.default_branch

    draft = load_draft(@base_branch, @compare_branch)

    @pull_request = Repos::PullRequests::BuildService.new(@repo, current_user, {
      source_branch: @compare_branch,
      target_branch: @base_branch,
      title:         draft[:title].presence || @compare_branch.to_s.gsub(/[-_]/, ' ').capitalize
    }).call

    @suggested_title = @pull_request.title
    @draft_body      = draft[:body].presence || pull_request_body_template
    @draft_options   = draft
    @draft_tickets   = draft_tickets(draft[:related_ticket_ids])

    load_reviewer_and_label_options
    load_compare_stats
    @ticket_candidates_url = repo_pull_request_ticket_candidates_path(params[:namespace], params[:repo_path])
  end

  # POST /:namespace/:repo_path/pull/draft
  def save_draft
    base_branch    = params[:base_branch].to_s
    compare_branch = params[:compare_branch].to_s
    write_draft(base_branch, compare_branch, draft_params)
    head :no_content
  end

  # GET /:namespace/:repo_path/pull/:iid
  def show
    return render_403 unless can?(current_user, :read, @pull_request)

    # The gate applies even without enabled jobs: required checks then never pass
    @cicd_gate = PullRequests::CheckGate.new(@pull_request).call
    @cicd_visible = Cicd::RepositoryAccess.enabled?(@repo)
    if @cicd_visible
      @cicd_checks = Cicd::PullRequestChecks.new(@pull_request, required: @cicd_gate.required_names)
      @cicd_can_rerun = @pull_request.opened? && can?(current_user, :push_code, @repo)
    end

    @pull_request.check_mergeability if @pull_request.opened?

    @conversation_items, @conversation_older_count, @conversation_before_id = Repos::PullRequests::ConversationService
                            .new(@pull_request, params, current_user, view_context).list

    load_pr_commits
    load_pr_diffs

    # @can_update keeps the state transitions (close / reopen / draft toggle in
    # the merge box); @can_edit is the narrower content permission — a closed
    # or merged pull request is read-only (PullRequestPolicy#edit!)
    @can_update = can?(current_user, :update, @pull_request)
    @can_edit   = can?(current_user, :edit, @pull_request)
    @can_merge  = can?(current_user, :accept_pr, @pull_request)
    @can_review = @pull_request.can_review?(current_user)
    # Computed verdicts (one query) for the reviewer sidebar, and the head
    # this page shows: the review form submits for it (ReviewSubmitService)
    @latest_verdict_reviews = @pull_request.latest_verdict_reviews
    @review_verdicts = @pull_request.review_verdicts(latest: @latest_verdict_reviews)
    @review_head_sha = @pull_request.diff_refs&.head_sha
    @diff_view  = params[:view].presence&.to_sym == :split ? :split : :unified

    @can_edit_reviewers = @can_edit && current_user.can_change_pr_reviewer?(@pull_request)
    @base_branch = @pull_request.target_branch
    load_reviewer_and_label_options if @can_edit
    load_linked_tickets
    @ticket_candidates_url = repo_pull_request_ticket_candidates_path(params[:namespace], params[:repo_path])
  end

  # PATCH /:namespace/:repo_path/pull/:iid
  # JSON for the sidebar attribute pickers; a Turbo Stream for the linked
  # tickets dropdown, which replaces the sidebar list only (the open menu
  # stays as it is).
  def update
    # Content edits only (PullRequestPolicy#edit!); the Turbo Stream reply
    # re-renders the linked ticket rows, whose unlink buttons read @can_edit
    @can_edit = can?(current_user, :edit, @pull_request)
    return render_403 unless @can_edit

    linked_before = @pull_request.related_ticket_ids if params[:pull_request]&.key?(:related_ticket_ids)
    result = Repos::PullRequests::UpdateService.new(
      @repo, current_user, update_params
    ).call(@pull_request)

    if result.success?
      respond_to do |format|
        format.json { render json: { message: t('repos.pull_requests.show.update_success') } }
        format.turbo_stream do
          load_linked_tickets
          streams = [ turbo_stream.replace('pr_linked_ticket_rows', partial: 'repo_pull_requests/linked_ticket_rows') ]
          # The reply is streams only, so the confirmation rides along as a
          # `flash` action (application.js) — silent when nothing changed
          if linked_before && (message = linked_tickets_message(linked_before))
            streams << helpers.turbo_stream_action_tag(:flash, type: 'notice', message:)
          end
          render turbo_stream: streams
        end
      end
    else
      render json: { error: result.message }, status: :unprocessable_entity
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/merge
  def merge
    result = Repos::PullRequests::MergeService.new(
      @repo, current_user, params.permit(:merge_type, :message).to_h.merge(remote_ip: request.remote_ip)
    ).call(@pull_request)

    if result.success?
      redirect_to pr_path, notice: t('repos.pull_requests.show.merge_success')
    else
      redirect_to pr_path, alert: result.message
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/close
  def close
    return render_403 unless can?(current_user, :update, @pull_request)

    @pull_request.updated_by_id = current_user.id
    if @pull_request.may_close? && @pull_request.close!
      redirect_to pr_path, notice: t('repos.pull_requests.show.close_success')
    else
      redirect_to pr_path, alert: t('repos.pull_requests.errors.merge_already_done')
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/reopen
  def reopen
    return render_403 unless can?(current_user, :update, @pull_request)

    result = Repos::PullRequests::ReopenService.new(@repo, current_user, {}, @pull_request).call
    if result.success?
      redirect_to pr_path, notice: t('repos.pull_requests.show.reopen_success')
    else
      redirect_to pr_path, alert: result.message
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/toggle_draft
  def toggle_draft
    return render_403 unless can?(current_user, :update, @pull_request)

    Repos::PullRequests::ToggleDraftService
      .new(@repo, current_user, {}, @pull_request)
      .call(draft: !@pull_request.draft?)
    redirect_to pr_path
  end

  # POST /:namespace/:repo_path/pull
  def create
    result = Repos::PullRequests::CreateService.new(
      @repo, current_user, pull_request_params
    ).call

    if result.persisted?
      delete_draft(
        params.dig(:pull_request, :target_branch).to_s,
        params.dig(:pull_request, :source_branch).to_s
      )
      redirect_to repo_pull_request_path(params[:namespace], params[:repo_path], iid: result.iid),
                  notice: t('repos.pull_requests.create.success')
    else
      @pull_request    = result
      @base_branch     = result.target_branch
      @compare_branch  = result.source_branch
      @suggested_title = params.dig(:pull_request, :title)
      @draft_body      = params.dig(:pull_request, :body)
      @draft_options   = {}
      @draft_tickets   = draft_tickets(params.dig(:pull_request, :related_ticket_ids))
      load_reviewer_and_label_options
      load_compare_stats
      @ticket_candidates_url = repo_pull_request_ticket_candidates_path(params[:namespace], params[:repo_path])
      render :new, status: :unprocessable_entity
    end
  end

  private

  # Default body for the new-PR form: the team's custom template, else
  # templates/PULL_REQUEST.<locale>.md (personal repos have no team).
  def pull_request_body_template
    TeamTemplates::Resolver.new(@repo.team).content(TeamTemplate::KIND_PULL_REQUEST)
  end

  def load_pull_request
    return unless params[:iid].to_s.match?(/\A\d+\z/)
    @pull_request = @repo.pull_requests.find_by!(iid: params[:iid])
  end

  # Linked tickets the viewer may read — open ones first, the finished ones
  # after them — plus how many linked ones stay hidden from them (a private
  # ticket, a deleted one) and which readable ones were moved to another
  # repository since they were linked.
  def load_linked_tickets
    # The write path (sync_related_tickets) loads these associations before it
    # changes the links, and a loaded association is never refreshed by
    # preloading — start from a clean slate so the rows show the new links
    @pull_request.related_tickets.reset
    @pull_request.related_ticket_links.reset
    ActiveRecord::Associations::Preloader.new(
      records: [ @pull_request ],
      associations: { related_tickets: [ :repo, :team, :ticket_type, :ticket_state, :ticket_field_values ] }
    ).call
    @linked_tickets = @pull_request.readable_related_tickets(current_user)
    # Links to a ticket the user cannot read (recycled tickets are simply gone)
    @private_ticket_count = @pull_request.related_tickets.reject(&:in_recycle_bin?).size - @linked_tickets.size
  end

  # Confirmation of a sidebar ticket link change, naming the tickets in
  # paired quotes so the flash renders them bold italic. nil when the links
  # did not change (a ticket the user cannot link was toggled).
  def linked_tickets_message(ids_before)
    ids_after = @pull_request.related_ticket_ids
    linked    = ids_after - ids_before
    unlinked  = ids_before - ids_after
    return if linked.empty? && unlinked.empty?

    changed = linked.any? ? linked : unlinked
    idents  = Ticket.where(id: changed).pluck(:ident)
    tickets = idents.map { |ident| "\"#{ident}\"" }.join(', ')
    if linked.any?
      t('repos.pull_requests.show.sidebar.tickets_linked', count: idents.size, tickets:)
    else
      t('repos.pull_requests.show.sidebar.tickets_unlinked', count: idents.size, tickets:)
    end
  end

  # Tickets preselected in the new-PR form (the draft's or the submitted
  # related_ticket_ids), in the ticket select's item shape.
  def draft_tickets(raw_ids)
    ids = Array(raw_ids).flat_map { |id| id.to_s.split(',') }.map(&:to_i).reject(&:zero?)
    return [] if ids.empty?

    tickets = Ticket.where(id: ids).includes(:repo, :ticket_state, :ticket_field_values)
    Repos::PullRequests::TicketCandidatesService.json(tickets, page_path: helpers.method(:ticket_page_path))[:items]
  end

  # Candidates for the new-PR reviewer / label pickers. When the target branch
  # has a protection policy with review members, reviewers are enforced by the
  # policy and cannot be chosen manually (mirrors CreateService#setup_reviewers).
  def load_reviewer_and_label_options
    policy = BranchProtectionPolicy.resolve_for(@repo, @base_branch)
    policy_members = policy&.members&.where(permission_type: %w[reviewer maintainer]) || []

    @policy_enforced_reviewers = User.where(id: policy_members.map(&:user_id)).map { |u| lean_user(u) }
    @reviewer_candidates       = @policy_enforced_reviewers.any? ? [] : @repo.can_assignee_users.map { |u| lean_user(u) }

    # PR labels are team-only; personal repo labels stay for tickets
    @label_options = @repo.team_scoped? ? @repo.team.labels.order(:name).map { |l| { id: l.id, name: l.name, color: l.color } } : []
  end

  def lean_user(user)
    display_name = user.name.presence || user.username
    { id: user.id, name: display_name, avatar_url: user.avatar_url }
  end

  def pr_path
    repo_pull_request_path(params[:namespace], params[:repo_path], iid: @pull_request.iid)
  end

  def update_params
    params.require(:pull_request)
          .permit(:title, :body, :target_branch, :draft, :prune_branch, :close_related_ticket,
                  :reviewer_ids, :label_ids, :related_ticket_ids, related_ticket_ids: [])
          .to_h.symbolize_keys
  end

  def load_pr_commits
    all_commits    = @pull_request.commits
    @total_commits = all_commits.size
    @commits       = all_commits.first(PAGE_SIZE_LG)
    @more_commits  = @total_commits > PAGE_SIZE_LG
    emails = @commits.map(&:author_email).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  rescue => e
    Rails.logger.warn "PR commits load failed — #{e.message}"
    @total_commits, @commits, @more_commits, @commit_users_by_email = 0, [], false, {}
  end

  def load_pr_diffs
    all_diff_files    = @pull_request.diffs(expanded: true).diff_files
    @total_diff_files = all_diff_files.size
    @total_added      = all_diff_files.sum(&:added_lines)
    @total_removed    = all_diff_files.sum(&:removed_lines)
    @diff_files       = all_diff_files.first(PAGE_SIZE_SM)
    @more_diffs       = @total_diff_files > PAGE_SIZE_SM
    @all_diff_files   = all_diff_files
    @diff_from        = @pull_request.diff_refs.base_sha
    @diff_to          = @pull_request.diff_refs.head_sha
  rescue => e
    Rails.logger.warn "PR diffs load failed — #{e.message}"
    @total_diff_files, @total_added, @total_removed = 0, 0, 0
    @diff_files, @more_diffs, @all_diff_files = [], false, []
  end

  DRAFT_TTL = 30.minutes

  def draft_key(base_branch, compare_branch)
    branch_digest = Digest::SHA256.hexdigest("#{compare_branch}:#{base_branch}")[0, 16]
    "pr_draft:#{current_user.id}:#{@repo.id}:#{branch_digest}"
  end

  def write_draft(base_branch, compare_branch, data)
    Rails.cache.write(draft_key(base_branch, compare_branch), data.to_json, expires_in: DRAFT_TTL)
  end

  def load_draft(base_branch, compare_branch)
    raw = Rails.cache.read(draft_key(base_branch, compare_branch))
    raw ? JSON.parse(raw, symbolize_names: true) : {}
  rescue
    {}
  end

  def delete_draft(base_branch, compare_branch)
    Rails.cache.delete(draft_key(base_branch, compare_branch))
  end

  def pull_request_params
    nested = params.fetch(:pull_request, {}).permit(
      :title, :body, :source_branch, :target_branch,
      :draft, :prune_branch, :close_related_ticket,
      :reviewer_ids, :label_ids, :related_ticket_ids, related_ticket_ids: []
    ).to_h.symbolize_keys

    # title and options may arrive at the top level when form_with uses url: without model:
    top_level = params.permit(:title, :draft, :prune_branch, :close_related_ticket).to_h.symbolize_keys

    top_level.merge(nested)
  end

  def draft_params
    params.permit(:title, :body, :draft, :prune_branch, :close_related_ticket, :related_ticket_ids, related_ticket_ids: []).to_h
  end

  def load_compare_stats
    compare = Git::CompareService.new(@repo).call(@base_branch, @compare_branch)
    @commit_count    = compare.commit_count
    @diff_file_count = compare.diffs(expanded: false).diff_files.size
  rescue => e
    Rails.logger.warn "PR compare stats failed — #{e.message}"
    @commit_count    = nil
    @diff_file_count = nil
  end

  def require_pr_enabled!
    return if @repo.pr_enabled?
    respond_to do |format|
      format.html { redirect_to repo_pull_requests_path(params[:namespace], params[:repo_path]), alert: t('repos.feature_disabled.pull_requests') }
      format.json { render json: { error: t('repos.feature_disabled.pull_requests') }, status: :forbidden }
    end
  end
end
