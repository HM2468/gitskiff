# frozen_string_literal: true

class Repos::PullRequestsController < Repos::BaseController
  # The sidebar's set-valued fields: a change to one of them answers a
  # Turbo Stream that updates the sidebar and the timeline in place (#update)
  SIDEBAR_FIELDS = %i[reviewer_ids label_ids related_ticket_ids].freeze

  before_action :load_pull_request, only: %i[show update merge revert close reopen toggle_draft]

  # GET /:namespace/:repo_path/pulls
  def index
    @state = index_params[:state].presence || 'open'

    # Counts must come from the scope BEFORE the state filter, otherwise the
    # inactive tabs always show 0.
    base   = PullRequests::ListService.new(
      current_user, index_params.to_h.merge(state: 'all')
    ).call(repo: @repo)
    counts = PullRequest.counts_by_state(base)

    scope = case @state
            when 'closed' then base.closed
            when 'merged' then base.merged
            else               base.opened
            end

    @prs          = scope.distinct
                         .includes(:author, :labels, :repo)
                         .page(page_param).per(PAGE_SIZE_LG)
    @open_count   = counts[:opened_count]
    @merged_count = counts[:merged_count]
    @closed_count = counts[:closed_count]
    @filters      = index_params.to_h.compact_blank

    @filter_members = @repo.member_users.order(:username).select(:id, :name, :username, :avatar).to_a
  end

  # GET /:namespace/:repo_path/pull/new
  def new
    @base_branch    = params[:base]    || @repo.default_branch
    @compare_branch = params[:compare] || @repo.default_branch

    draft = load_draft(@base_branch, @compare_branch)

    @pull_request = PullRequests::BuildService.new(@repo, current_user, {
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

    @conversation_items, @conversation_older_count, @conversation_before_id = PullRequests::ConversationService
                            .new(@pull_request, params, current_user, view_context).list

    load_pr_commits
    load_pr_diffs

    # @can_update keeps the state transitions (close / reopen / draft toggle in
    # the merge box); @can_edit is the narrower content permission — a closed
    # or merged pull request is read-only (PullRequestPolicy#edit!)
    @can_update = can?(current_user, :update, @pull_request)
    @can_edit   = can?(current_user, :edit, @pull_request)
    @can_merge  = can?(current_user, :accept_pr, @pull_request)
    @can_revert = can?(current_user, :revert, @pull_request)
    # The review form: an assigned reviewer other than the author
    # (PrReviewable#can_review?) with Repo Developer on the repository
    @can_review = can?(current_user, :review, @repo) && @pull_request.can_review?(current_user)
    # The head this page shows: the review form submits for it (ReviewSubmitService)
    @review_head_sha = @pull_request.diff_refs&.head_sha
    @diff_view  = params[:view].presence&.to_sym == :split ? :split : :unified

    prepare_sidebar
    load_linked_tickets
    @ticket_candidates_url = repo_pull_request_ticket_candidates_path(params[:namespace], params[:repo_path])
  end

  # PATCH /:namespace/:repo_path/pull/:iid
  # JSON for the title / body editors (they reload the page themselves). The
  # sidebar pickers — reviewers, labels, linked tickets — ask for a Turbo
  # Stream instead: it replaces only the sections the change touched, appends
  # the operate logs it wrote to the conversation timeline and confirms with
  # a `flash` action, all without a reload.
  def update
    # Content edits only (PullRequestPolicy#edit!); the stream reply
    # re-renders the sidebar sections, whose buttons read @can_edit
    @can_edit = can?(current_user, :edit, @pull_request)
    return render_403 unless @can_edit

    attrs  = update_params
    before = sidebar_state(attrs)
    changed = content_changes(attrs)
    result  = PullRequests::UpdateService.new(
      @repo, current_user, attrs
    ).call(@pull_request)

    if result.success?
      respond_to do |format|
        format.json { render json: { message: update_message(changed) } }
        format.turbo_stream do
          load_linked_tickets if before[:ticket_ids]
          prepare_sidebar
          render turbo_stream: sidebar_streams(before)
        end
      end
    else
      render json: { error: result.message }, status: :unprocessable_entity
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/merge
  def merge
    result = PullRequests::MergeService.new(
      @repo, current_user, params.permit(:merge_type, :message).to_h.merge(remote_ip: request.remote_ip)
    ).call(@pull_request)

    if result.success?
      redirect_to pr_path, notice: t('repos.pull_requests.show.merge_success')
    else
      redirect_to pr_path, alert: result.message
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/revert
  def revert
    return render_403 unless can?(current_user, :revert, @pull_request)

    result = PullRequests::RevertService.new(@repo, current_user).call(@pull_request)
    if result.success?
      redirect_to repo_pull_request_path(params[:namespace], params[:repo_path], iid: result.payload[:pull_request].iid),
                  notice: t('repos.pull_requests.show.revert_success')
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

    result = PullRequests::ReopenService.new(@repo, current_user, {}, @pull_request).call
    if result.success?
      redirect_to pr_path, notice: t('repos.pull_requests.show.reopen_success')
    else
      redirect_to pr_path, alert: result.message
    end
  end

  # POST /:namespace/:repo_path/pull/:iid/toggle_draft
  def toggle_draft
    return render_403 unless can?(current_user, :update, @pull_request)

    PullRequests::ToggleDraftService
      .new(@repo, current_user, {}, @pull_request)
      .call(draft: !@pull_request.draft?)
    redirect_to pr_path
  end

  # POST /:namespace/:repo_path/pull
  def create
    result = PullRequests::CreateService.new(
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

  def index_params
    params.permit(:state, :author_id, :reviewer_id,
                  :label_ids, :single_label_id, :search, :sort, :direction,
                  :page, :per_page)
  end

  # Default body for the new-PR form: the team's custom template, else
  # templates/PULL_REQUEST.<locale>.md (personal repos have no team).
  def pull_request_body_template
    TeamTemplates::Resolver.new(@repo.team).content(TeamTemplate::KIND_PULL_REQUEST)
  end

  def load_pull_request
    return unless params[:iid].to_s.match?(Gitskiff::Regex::ONLY_DIGITS)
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

  # The sidebar state a picker change is compared against, captured before
  # the update runs — empty unless the request carries one of SIDEBAR_FIELDS.
  # :log_id is the newest operate log id, the mark after which the request's
  # own logs come (reviewer / label / ticket changes all write one).
  def sidebar_state(attrs)
    return {} unless SIDEBAR_FIELDS.any? { |field| attrs.key?(field) }

    {
      log_id:       @pull_request.operate_logs.maximum(:id) || 0,
      reviewer_ids: attrs.key?(:reviewer_ids) ? current_reviewer_ids : nil,
      label_ids:    attrs.key?(:label_ids) ? current_label_ids : nil,
      ticket_ids:   attrs.key?(:related_ticket_ids) ? @pull_request.related_ticket_ids : nil
    }
  end

  # The Turbo Stream reply of #update: the sidebar section of every field the
  # request carried (re-rendered from the server's state — the service keeps
  # code owners and drops ids the user may not pick), the operate logs the
  # update wrote appended to the timeline, and the confirmation flash.
  def sidebar_streams(before)
    streams = []

    if before[:reviewer_ids]
      streams << turbo_stream.replace('pr_sidebar_reviewers', partial: 'repos/pull_requests/sidebar_reviewers')
    end
    if before[:label_ids] && @repo.team_scoped?
      streams << turbo_stream.replace('pr_sidebar_labels', partial: 'repos/pull_requests/sidebar_labels')
    end
    if before[:ticket_ids]
      streams << turbo_stream.replace('pr_linked_ticket_rows', partial: 'repos/pull_requests/linked_ticket_rows')
    end

    streams.concat(activity_streams(before[:log_id]))
    # The reply is streams only, so the confirmation rides along as a `flash`
    # action (application.js) — silent when nothing changed
    if (message = sidebar_message(before))
      streams << helpers.turbo_stream_action_tag(:flash, type: 'notice', message:)
    end
    streams
  end

  # The operate logs the update wrote, appended to the loaded timeline — the
  # list is chronological, newest last — and the "no comments yet" hint
  # dropped with the first entry.
  def activity_streams(log_id_before)
    return [] unless log_id_before

    logs = @pull_request.operate_logs.where('id > ?', log_id_before).order(:id).includes(:user).to_a
    return [] if logs.empty?

    items = PullRequests::ConversationService.new(@pull_request, params, current_user, view_context)
                                                   .operate_log_items(logs)
    [
      turbo_stream.remove('pr_conversation_empty'),
      turbo_stream.append('pr_conversation_items', partial: 'repos/pull_requests/conversation_items',
                                                     locals: { items:, pull_request: @pull_request })
    ]
  end

  # Flash confirming the sidebar change: the first of reviewer, label and
  # ticket changes that actually changed something (the pickers send one
  # field at a time). nil when nothing changed.
  def sidebar_message(before)
    if before[:reviewer_ids]
      message = reviewers_message(before[:reviewer_ids])
      return message if message
    end
    if before[:label_ids]
      message = labels_message(before[:label_ids])
      return message if message
    end
    linked_tickets_message(before[:ticket_ids]) if before[:ticket_ids]
  end

  # The title / body the request really changes, read before the update runs
  # (the service's final updated_at touch hides them from previous_changes) —
  # the inline editors (JSON replies) save one content field each
  def content_changes(attrs)
    %i[title body].select { |field| attrs.key?(field) && attrs[field].to_s != @pull_request.public_send(field).to_s }
  end

  # Confirmation of a JSON save: names the one content field that changed,
  # generic for anything else (sidebar fields, both at once, nothing)
  def update_message(changed)
    key = if changed == %i[title]     then 'title_update_success'
          elsif changed == %i[body]   then 'description_update_success'
          else                             'update_success'
          end
    t("repos.pull_requests.show.#{key}")
  end

  # "Reviewer X, Y removed" / "Reviewer Z added": a change that both removed
  # and added reports the removals. Names are wrapped in paired quotes so
  # the flash renders them bold italic.
  def reviewers_message(ids_before)
    ids_after = current_reviewer_ids
    removed   = ids_before - ids_after
    added     = ids_after - ids_before
    return if removed.empty? && added.empty?

    if removed.any?
      t('repos.pull_requests.show.sidebar.reviewers_removed', count: removed.size, names: quoted(user_names(removed)))
    else
      t('repos.pull_requests.show.sidebar.reviewers_added', count: added.size, names: quoted(user_names(added)))
    end
  end

  def labels_message(ids_before)
    ids_after = current_label_ids
    removed   = ids_before - ids_after
    added     = ids_after - ids_before
    return if removed.empty? && added.empty?

    if removed.any?
      t('repos.pull_requests.show.sidebar.labels_removed', count: removed.size, names: quoted(label_names(removed)))
    else
      t('repos.pull_requests.show.sidebar.labels_added', count: added.size, names: quoted(label_names(added)))
    end
  end

  def quoted(names)
    names.map { |name| "\"#{name}\"" }.join(', ')
  end

  # Display names of the given users, in the given order.
  def user_names(ids)
    User.where(id: ids).index_by(&:id).values_at(*ids).compact.map { |u| u.name.presence || u.username }
  end

  def label_names(ids)
    Label.where(id: ids).index_by(&:id).values_at(*ids).compact.map(&:name)
  end

  # Reviewers / labels as the table holds them now: read through the
  # association scope, since a loaded association would answer its stale
  # in-memory list after the update changed it.
  def current_reviewer_ids
    @pull_request.pr_reviewers.scope.pluck(:user_id)
  end

  def current_label_ids
    @pull_request.label_pull_request_refs.scope.pluck(:label_id)
  end

  # Ivars of the sidebar section partials (reviewers / labels), shared by
  # #show and the Turbo Stream reply of #update: the computed verdicts of the
  # reviewer rows, the picker candidates and the branch of the protection
  # policy that may enforce reviewers.
  def prepare_sidebar
    @latest_verdict_reviews = @pull_request.latest_verdict_reviews
    @review_verdicts = @pull_request.review_verdicts(latest: @latest_verdict_reviews)
    @base_branch = @pull_request.target_branch
    @can_edit_reviewers = @can_edit && current_user.can_change_pr_reviewer?(@pull_request)
    load_reviewer_and_label_options if @can_edit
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
    idents  = Ticket.where(id: changed).includes(:ticket_type).map(&:ident)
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

    tickets = Ticket.where(id: ids).includes(:repo, :ticket_state, :ticket_field_values, :ticket_type)
    PullRequests::TicketCandidatesService.json(tickets, page_path: helpers.method(:ticket_page_path))[:items]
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

  # First page of the Commits tab; "Load more" fetches the following pages
  # from repos/diffs#compare_commits with the same per_page (see the show view).
  def load_pr_commits
    all_commits    = @pull_request.commits
    @total_commits = all_commits.size
    @commits       = all_commits.first(PAGE_SIZE_ML)
    @more_commits  = @total_commits > PAGE_SIZE_ML
    emails = @commits.map(&:author_email).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  rescue => e
    Rails.logger.warn "PR commits load failed — #{e.message}"
    @total_commits, @commits, @more_commits, @commit_users_by_email = 0, [], false, {}
  end

  def load_pr_diffs
    refs = @pull_request.diff_refs
    @all_diff_files = PullRequests::DiffPreview.new(@repo, refs.base_sha, refs.head_sha).entries
    @total_diff_files = @all_diff_files.size
    @total_added = @all_diff_files.sum(&:added_lines)
    @total_removed = @all_diff_files.sum(&:removed_lines)
  rescue StandardError => e
    Rails.logger.warn "PR diff directory load failed — #{e.message}"
    @diff_directory_failed = true
    @all_diff_files = []
    @total_diff_files = @total_added = @total_removed = 0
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
end
