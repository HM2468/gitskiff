# frozen_string_literal: true

class RepoSettingsController < RepoResourceController
  before_action :authenticate_user!
  WEB_HOOK_ACTIONS   = %i[web_hooks edit_web_hook create_web_hook update_web_hook destroy_web_hook test_web_hook
                          web_hook_deliveries redeliver_web_hook].freeze
  DEPLOY_KEY_ACTIONS = %i[deploy_keys create_deploy_key destroy_deploy_key toggle_deploy_key].freeze
  LFS_ACTIONS        = %i[lfs_files].freeze

  before_action :authorize_admin_repo!, except: WEB_HOOK_ACTIONS + DEPLOY_KEY_ACTIONS + LFS_ACTIONS
  before_action -> { authorize_repo_setting!(:webhook) },    only: WEB_HOOK_ACTIONS
  before_action -> { authorize_repo_setting!(:deploy_key) }, only: DEPLOY_KEY_ACTIONS
  before_action -> { authorize_repo_setting!(:lfs) },        only: LFS_ACTIONS

  # GET /:namespace/:repo_path/settings
  def show
    redirect_to repo_settings_basic_path(params[:namespace], params[:repo_path])
  end

  # GET /:namespace/:repo_path/settings/basic
  def basic; end

  # PATCH /:namespace/:repo_path/settings/basic
  def update_basic
    result = Repos::Settings::UpdateBasicService.new(@repo, current_user, basic_params.to_h.symbolize_keys).call
    if result.success?
      flash[:notice] = t('repos.settings.basic.save_success')
      redirect_to repo_settings_basic_path(params[:namespace], @repo.path)
    else
      flash.now[:alert] = result.message
      render :basic, status: :unprocessable_entity
    end
  end

  # GET /:namespace/:repo_path/settings/features
  def features; end

  # PATCH /:namespace/:repo_path/settings/features
  def update_features
    result = Repos::Settings::UpdateFeatureTogglesService.new(@repo, current_user, features_params.to_h.symbolize_keys).call
    if result.success?
      render json: { ok: true }
    else
      render json: { ok: false, error: result.message }, status: :unprocessable_entity
    end
  end

  # GET /:namespace/:repo_path/settings/members
  def members
    load_members_page
  end

  # GET /:namespace/:repo_path/settings/member_candidates
  # Candidate users for a new repo member at the given access_level.
  # Excludes existing repo members AND team members whose role already
  # derives an equal or higher level (max semantics: such a grant would
  # never take effect, so it must not be offered).
  def member_candidates
    level = RepoMember.access_levels[params[:access_level].to_s] || RepoMember::DEVELOPER

    users = User.active.select(:id, :name, :username, :avatar)
                .where.not(id: @repo.repo_members.select(:user_id))
    users = users.where.not(id: @repo.creator_id) if @repo.creator_id.present?

    if @repo.team_scoped?
      covered_role_ids = @repo.team.available_roles.select { |role| role.repo_access_level >= level }.map(&:id)
      if covered_role_ids.any?
        users = users.where.not(id: TeamMember.where(team_id: @repo.team_id, role_id: covered_role_ids).select(:user_id))
      end
    end

    query = params[:q].to_s.strip.downcase
    users = users.where('LOWER(username) LIKE :q OR LOWER(name) LIKE :q', q: "%#{query}%") if query.present?
    users = users.order(Arel.sql('LOWER(username) ASC')).page(page_param).per(per_page_param)

    render json: {
      items: users.map { |user| lean_user(user) },
      total: users.total_count
    }
  end

  # POST /:namespace/:repo_path/settings/members
  def create_member
    user_ids = params[:user_ids].to_s.split(',').map(&:strip).reject(&:blank?).uniq
    target_users = User.active.where(id: user_ids).to_a
    if target_users.empty?
      flash[:alert] = t('repos.settings.members.user_not_found')
      return redirect_to repo_settings_members_path(params[:namespace], params[:repo_path])
    end

    errors = []
    target_users.each do |target_user|
      member = @repo.repo_members.build(
        user: target_user,
        access_level: member_params[:access_level],
        invited_by: current_user
      )
      return render_403 unless can?(current_user, :create, member)

      errors << "#{target_user.username}: #{member.errors.full_messages.first}" unless member.save
    end

    if errors.empty?
      flash[:notice] = t('repos.settings.members.save_success')
    else
      flash[:alert] = errors.join('; ')
    end
    redirect_to repo_settings_members_path(params[:namespace], params[:repo_path])
  end

  # DELETE /:namespace/:repo_path/settings/members/:id
  def destroy_member
    member = @repo.repo_members.find(params[:id])
    return render_403 unless can?(current_user, :destroy, member)

    if member.destroy
      flash[:notice] = t('repos.settings.members.remove_success')
    else
      flash[:alert] = member.errors.full_messages.first
    end
    redirect_to repo_settings_members_path(params[:namespace], params[:repo_path])
  end

  # GET /:namespace/:repo_path/settings/branch_protection
  def branch_protection
    load_branch_protection_page
  end

  # GET /:namespace/:repo_path/settings/branch_protection/:id/edit
  def edit_branch_protection
    load_branch_protection_page(find_branch_protection_policy)
    render :branch_protection
  end

  # POST /:namespace/:repo_path/settings/branch_protection
  def create_branch_protection
    policy = @repo.branch_protection_policies.build(created_by: current_user)
    save_branch_protection_policy(policy)

    flash[:notice] = t('repos.settings.branch_protection.save_success')
    redirect_to repo_settings_branch_protection_path(params[:namespace], params[:repo_path])
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ArgumentError => e
    flash.now[:alert] = e.message
    load_branch_protection_page(policy || @repo.branch_protection_policies.build)
    render :branch_protection, status: :unprocessable_entity
  end

  # PATCH /:namespace/:repo_path/settings/branch_protection/:id
  def update_branch_protection
    policy = find_branch_protection_policy
    save_branch_protection_policy(policy)

    flash[:notice] = t('repos.settings.branch_protection.save_success')
    redirect_to repo_settings_branch_protection_path(params[:namespace], params[:repo_path])
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ArgumentError => e
    flash.now[:alert] = e.message
    load_branch_protection_page(policy || find_branch_protection_policy)
    render :branch_protection, status: :unprocessable_entity
  end

  # PATCH /:namespace/:repo_path/settings/branch_protection/:id/state
  # Lightweight state-only toggle from the policy list (does not touch
  # targets/exceptions/members like the full update does).
  def toggle_branch_protection_state
    policy = find_branch_protection_policy
    state = params[:state] == 'active' ? 'active' : 'disabled'
    policy.update!(state:)

    flash[:notice] = t('repos.settings.branch_protection.save_success')
    redirect_to repo_settings_branch_protection_path(params[:namespace], params[:repo_path])
  end

  # DELETE /:namespace/:repo_path/settings/branch_protection/:id
  def destroy_branch_protection
    find_branch_protection_policy.destroy!
    flash[:notice] = t('repos.settings.branch_protection.delete_success')
    redirect_to repo_settings_branch_protection_path(params[:namespace], params[:repo_path])
  end

  # GET /:namespace/:repo_path/settings/web_hooks
  def web_hooks
    @web_hooks = @repo.hooks.order(created_at: :desc)
    @grouped_events = EventBus::Registry.grouped_for_ui(kind: :custom)
  end

  # GET /:namespace/:repo_path/settings/web_hooks/:id/edit
  def edit_web_hook
    @web_hook = @repo.hooks.find(params[:id])
    @web_hooks = @repo.hooks.order(created_at: :desc)
    @grouped_events = EventBus::Registry.grouped_for_ui(kind: :custom)
    render :web_hooks
  end

  # POST /:namespace/:repo_path/settings/web_hooks
  def create_web_hook
    @web_hook = @repo.hooks.build(web_hook_params)
    @web_hook.team_id  = @repo.team_id.to_i
    @web_hook.creator  = current_user
    @web_hook.hook_type = 'custom'
    if @web_hook.save
      flash[:notice] = t('repos.settings.web_hooks.save_success')
    else
      flash[:alert] = @web_hook.errors.full_messages.first
    end
    redirect_to repo_settings_web_hooks_path(params[:namespace], params[:repo_path])
  end

  # PATCH /:namespace/:repo_path/settings/web_hooks/:id
  def update_web_hook
    @web_hook = @repo.hooks.find(params[:id])
    attrs = web_hook_params
    # The stored secret is never echoed back to the form; blank means keep it
    attrs.delete(:auth_secret) if attrs[:auth_secret].blank?
    if @web_hook.update(attrs)
      flash[:notice] = t('repos.settings.web_hooks.save_success')
      redirect_to repo_settings_web_hooks_path(params[:namespace], params[:repo_path])
    else
      flash.now[:alert] = @web_hook.errors.full_messages.first
      @web_hooks = @repo.hooks.order(created_at: :desc)
      @grouped_events = EventBus::Registry.grouped_for_ui(kind: :custom)
      render :web_hooks, status: :unprocessable_entity
    end
  end

  # DELETE /:namespace/:repo_path/settings/web_hooks/:id
  def destroy_web_hook
    @repo.hooks.find(params[:id]).destroy!
    flash[:notice] = t('repos.settings.web_hooks.delete_success')
    redirect_to repo_settings_web_hooks_path(params[:namespace], params[:repo_path])
  end

  # POST /:namespace/:repo_path/settings/web_hooks/:id/test
  def test_web_hook
    hook = @repo.hooks.find(params[:id])
    EventBus::WebhookTestService.new(hook, event_key: params[:event_key]).call
    redirect_to repo_settings_web_hook_deliveries_path(params[:namespace], params[:repo_path], hook),
                notice: t('repos.settings.web_hooks.test_success')
  end

  # GET /:namespace/:repo_path/settings/web_hooks/:id/deliveries
  def web_hook_deliveries
    @hook = @repo.hooks.find(params[:id])
    @deliveries = @hook.deliveries.includes(:notify_event, :notify_logs).order(id: :desc)
                       .page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
  end

  # POST /:namespace/:repo_path/settings/web_hooks/:id/deliveries/:delivery_id/redeliver
  def redeliver_web_hook
    hook = @repo.hooks.find(params[:id])
    EventBus::WebhookRedeliverService.new(hook.deliveries.find(params[:delivery_id])).call
    redirect_to repo_settings_web_hook_deliveries_path(params[:namespace], params[:repo_path], hook),
                notice: t('repos.settings.web_hooks.redeliver_success')
  end

  # GET /:namespace/:repo_path/settings/deploy_keys
  def deploy_keys
    @deploy_keys = @repo.repo_key_refs.includes(:deploy_key).order(created_at: :desc)
  end

  # POST /:namespace/:repo_path/settings/deploy_keys
  def create_deploy_key
    title   = params[:deploy_key][:title].to_s.strip
    key_val = params[:deploy_key][:key].to_s.strip
    enabled = ActiveModel::Type::Boolean.new.cast(params[:deploy_key][:enabled])

    dk = DeployKey.find_by(key: key_val) ||
         DeployKey.new(title:, key: key_val, user_id: current_user.id)

    unless dk.persisted?
      unless dk.valid?
        return render json: { ok: false, error: dk.errors.full_messages.first },
                      status: :unprocessable_entity
      end
      dk.save!
    end

    if @repo.exist_deploy_key_id?(dk.id)
      return render json: { ok: false, error: t('repos.settings.deploy_keys.errors.duplicate') },
                    status: :unprocessable_entity
    end

    ref = @repo.repo_key_refs.create!(deploy_key_id: dk.id, enabled:)
    render json: {
      ok: true,
      item: deploy_key_json(ref)
    }
  rescue ActiveRecord::RecordInvalid => e
    render json: { ok: false, error: e.message }, status: :unprocessable_entity
  end

  # DELETE /:namespace/:repo_path/settings/deploy_keys/:id
  def destroy_deploy_key
    ref = @repo.repo_key_refs.find(params[:id])
    ref.destroy!
    render json: { ok: true }
  rescue ActiveRecord::RecordNotFound
    render json: { ok: false }, status: :not_found
  end

  # PATCH /:namespace/:repo_path/settings/deploy_keys/:id/toggle_enabled
  def toggle_deploy_key
    ref = @repo.repo_key_refs.find(params[:id])
    ref.update!(enabled: !ref.enabled)
    render json: { ok: true, enabled: ref.enabled }
  rescue ActiveRecord::RecordNotFound
    render json: { ok: false }, status: :not_found
  end

  # GET /:namespace/:repo_path/settings/push_rules
  def push_rules
    @push_config = @repo.push_config || @repo.build_push_config
  end

  # PATCH /:namespace/:repo_path/settings/push_rules
  def update_push_rules
    config = @repo.push_config || @repo.build_push_config
    if config.update(push_rules_params)
      render json: { ok: true }
    else
      render json: { ok: false, error: config.errors.full_messages.first }, status: :unprocessable_entity
    end
  end

  # GET /:namespace/:repo_path/settings/readonly_files
  def readonly_files
    @readonly_items = @repo.readonly_items.order(:branch, :path)
  end

  # GET /:namespace/:repo_path/settings/lfs_files
  def lfs_files
    @page = (params[:page] || 1).to_i
    @page = 1 if @page < 1
    per_page = PAGE_SIZE_MD

    service = Repos::LfsObjectsService.new(@repo)
    @lfs_data = service.list(page: @page, per_page:)
    paths_by_oid = service.paths_by_oid
    @paths_by_oid = @lfs_data['objects'].to_h { |o| [ o['oid'], paths_by_oid[o['oid']] || {} ] }
    # Branch badges default to the default branch plus the two most
    # recently updated branches; the rest expand via "show more".
    @visible_branches = service.branch_order.first(3)
    @branch_count = service.branch_count
    @scan_limit = Repos::LfsObjectsService::MAX_SCANNED_BRANCHES
  rescue Repos::LfsObjectsService::LfsServerUnavailable => e
    Gitskiff::AppLogger.error("repo_settings#lfs_files: #{e.message}")
    flash.now[:alert] = t('repos.settings.lfs_files.server_unavailable')
    @lfs_data = { 'total' => 0, 'total_size' => 0, 'objects' => [] }
    @paths_by_oid = {}
    @visible_branches = []
    @branch_count = 0
    @scan_limit = Repos::LfsObjectsService::MAX_SCANNED_BRANCHES
  end

  # POST /:namespace/:repo_path/settings/readonly_files
  def create_readonly_file
    branch = readonly_file_params[:branch].to_s.strip
    path   = readonly_file_params[:path].to_s.strip

    if branch.blank? || path.blank?
      return render json: { ok: false, error: t('repos.settings.readonly_files.errors.branch_and_path_required') },
                    status: :unprocessable_entity
    end

    item = @repo.readonly_items.find_or_initialize_by(branch:, path:)
    if item.new_record?
      item.creator_id = current_user.id
      item.save!
      render json: { ok: true, item: { id: item.id, branch: item.branch, path: item.path } }
    else
      render json: { ok: false, error: t('repos.settings.readonly_files.errors.already_exists') },
             status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordInvalid => e
    render json: { ok: false, error: e.message }, status: :unprocessable_entity
  end

  # DELETE /:namespace/:repo_path/settings/readonly_files/:id
  def destroy_readonly_file
    item = @repo.readonly_items.find(params[:id])
    item.destroy!
    render json: { ok: true }
  rescue ActiveRecord::RecordNotFound
    render json: { ok: false, error: t('repos.settings.readonly_files.errors.not_found') },
           status: :not_found
  end

  # GET /:namespace/:repo_path/settings/danger
  def danger_zone; end

  # PATCH /:namespace/:repo_path/settings/visibility
  def update_visibility
    result = Repos::Settings::UpdateVisibilityService.new(@repo, current_user, visibility_params.to_h.symbolize_keys).call
    if result.success?
      flash[:notice] = t('repos.settings.danger.visibility_success')
    else
      flash[:alert] = result.message
    end
    redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
  end

  # PATCH /:namespace/:repo_path/settings/archive
  def update_archive
    result = Repos::Settings::UpdateArchiveService.new(@repo, current_user, archive_params.to_h.symbolize_keys).call
    archived = ActiveModel::Type::Boolean.new.cast(params.require(:repo)[:archived])
    if result.success?
      flash[:notice] = t("repos.settings.danger.#{archived ? 'archive' : 'unarchive'}_success")
    else
      flash[:alert] = result.message
    end
    redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
  end

  # POST /:namespace/:repo_path/settings/transfer
  def transfer_repo
    unless params[:confirm_name] == @repo.path_with_namespace
      flash[:alert] = t('repos.settings.danger.name_mismatch')
      return redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end

    # Transferring ownership away is as destructive as deleting from this
    # namespace's perspective, so it requires the destroy permission.
    return render_403 unless can?(current_user, :destroy, @repo)

    target = Namespace.find_by(complete_path: params[:target_namespace].to_s.strip)
    if target.nil?
      flash[:alert] = t('repos.transfer.errors.namespace_missing')
      return redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end
    if target.id == @repo.namespace_id
      flash[:alert] = t('repos.settings.danger.transfer_same_namespace')
      return redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end
    unless current_user.can?(:create_repo, target)
      flash[:alert] = t('repos.settings.danger.transfer_no_target_permission')
      return redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end

    msg = "Transfer(settings): user #{current_user.username} moves " \
          "#{@repo.path_with_namespace} to #{target.complete_path}"
    Repos::Transfer::TransferService.new.transfer(@repo, target, current_user.id, msg:)

    flash[:notice] = t('repos.settings.danger.transfer_success', target: target.complete_path)
    redirect_to "/#{@repo.reload.path_with_namespace}"
  rescue Repos::Transfer::TransferService::TransferError => e
    flash[:alert] = e.message
    redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
  end

  # DELETE /:namespace/:repo_path/settings/danger (destroy repo)
  def destroy_repo
    unless params[:confirm_name] == @repo.path_with_namespace
      flash[:alert] = t('repos.settings.danger.name_mismatch')
      return redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end

    result = Repos::DestroyService.new(@repo, current_user, request:).call
    if result.success?
      flash[:notice] = t('repos.settings.danger.delete_success')
      redirect_to dashboard_path(scope: :repos)
    else
      flash[:alert] = result.message
      redirect_to repo_settings_danger_path(params[:namespace], params[:repo_path])
    end
  end

  private

  def basic_params
    params.require(:repo).permit(:name, :path, :description, :default_branch)
  end

  def features_params
    params.require(:repo).permit(
      :issue_enabled, :pr_enabled, :wiki_enabled,
      :squash_enabled, :rebase_enabled,
      :readonly_enabled, :web_edit_enabled, :pr_close_issue_enabled,
      :forbid_force_push
    )
  end

  def member_params
    params.require(:repo_member).permit(:access_level)
  end

  def load_members_page
    # Candidates come from the remote system_users endpoint (all system users,
    # not just team members — repo members exist precisely to grant access
    # across team boundaries); existing members are excluded via exclude_ids.
    @repo_members = @repo.repo_members.includes(:user, :invited_by).order(access_level: :desc, created_at: :asc)
  end

  def authorize_repo_setting!(action)
    render_403 unless can?(current_user, action, @repo)
  end

  def web_hook_params
    p = params.require(:web_hook).permit(
      :url, :auth_type, :auth_header, :auth_secret, :description, :active,
      event_keys: [], event_filter: {},
      auth_config: WebHook::HMAC_DEFAULTS.keys, custom_headers: %i[name value]
    )
    # No rows submitted means every custom header was removed
    p[:custom_headers] ||= []
    # Treat unchecked active as false
    p[:active] = ActiveModel::Type::Boolean.new.cast(p[:active]) if p.key?(:active)
    p
  end

  def deploy_key_json(ref)
    dk = ref.deploy_key
    {
      id:          ref.id,
      title:       dk.title,
      fingerprint: dk.sha256_fingerprint_with_prefix,
      enabled:     ref.enabled,
      created_at:  ref.created_at.strftime('%Y-%m-%d')
    }
  end

  def push_rules_params
    p = params.require(:push_config).permit(
      :restrict_commit_message, :commit_message_regex,
      :restrict_author_email_suffix, :author_email_suffix,
      :require_author_email_registered,
      :restrict_file_size, :max_file_size,
      :restrict_push_own_commit,
      :except_manager
    )
    # Ensure max_file_size is always an integer, defaulting to 0 when blank
    p[:max_file_size] = p[:max_file_size].to_i if p.key?(:max_file_size)
    p
  end

  def readonly_file_params
    params.permit(:branch, :path)
  end

  def visibility_params
    params.require(:repo).permit(:visibility)
  end

  def archive_params
    params.require(:repo).permit(:archived)
  end

  def load_branch_protection_page(policy = nil)
    @branch_protection_policies = @repo.branch_protection_policies
                                       .includes(:targets, :exceptions, members: :user)
                                       .order(created_at: :desc)
    @branch_protection_policy = policy || @repo.branch_protection_policies.build(
      state: 'active',
      push_permission: 'no_one',
      merge_permission: 'admins',
      required_approval_count: 1,
      required_status_check_contexts: []
    )
    @branch_protection_target = @branch_protection_policy.targets.first ||
                                @branch_protection_policy.targets.build(target_type: 'exact')
    @branch_protection_form = if params[:branch_protection_policy].present?
                                branch_protection_form_values_from_params(params[:branch_protection_policy])
                              else
                                branch_protection_form_values(@branch_protection_policy)
                              end
    if params[:branch_protection_policy].present?
      @branch_protection_target.target_type = params[:branch_protection_policy][:target_type]
      @branch_protection_target.pattern = params[:branch_protection_policy][:pattern]
    end
    # Team members + direct repo members, deduplicated (can_assignee_users),
    # as lean hashes for the user_dropdown_list partial.
    @branch_protection_users = @repo.can_assignee_users.map { |user| lean_user(user) }
  end

  def find_branch_protection_policy
    @repo.branch_protection_policies.find(params[:id])
  end

  def save_branch_protection_policy(policy)
    attrs = branch_protection_policy_params

    ActiveRecord::Base.transaction do
      policy.assign_attributes(
        name: attrs[:name],
        state: attrs[:state],
        push_permission: attrs[:push_permission],
        merge_permission: attrs[:merge_permission],
        required_approval_count: attrs[:required_approval_count].to_i,
        required_status_check_contexts: parse_list(attrs[:required_status_check_contexts]),
        require_pull_request: boolean_param(attrs[:require_pull_request]),
        require_status_checks: boolean_param(attrs[:require_status_checks]),
        strict_status_checks: boolean_param(attrs[:strict_status_checks]),
        require_code_owner_review: boolean_param(attrs[:require_code_owner_review]),
        require_all_conversations_resolved: boolean_param(attrs[:require_all_conversations_resolved])
      )
      policy.save!

      replace_branch_protection_target(policy, attrs)
      replace_branch_protection_exceptions(policy, attrs)
      replace_branch_protection_members(policy, attrs)
    end
  end

  def replace_branch_protection_target(policy, attrs)
    target_type = attrs[:target_type].presence || 'exact'
    pattern = target_type == 'default' ? '*' : attrs[:pattern].to_s.strip

    policy.targets.destroy_all
    policy.targets.create!(
      repo_id: @repo.id,
      target_type:,
      pattern:
    )
  end

  def replace_branch_protection_exceptions(policy, attrs)
    policy.exceptions.destroy_all

    {
      exclude: attrs[:exclude_branches],
      readonly: attrs[:readonly_branches],
      unprotected: attrs[:unprotected_branches]
    }.each do |exception_type, value|
      parse_list(value).each do |branch_name|
        policy.exceptions.create!(
          repo_id: @repo.id,
          branch_name:,
          exception_type: exception_type.to_s
        )
      end
    end
  end

  def replace_branch_protection_members(policy, attrs)
    policy.members.destroy_all

    %w[reviewer maintainer pusher merger bypasser].each do |permission_type|
      users = resolve_branch_protection_users(attrs["#{permission_type}_members"])
      users.each do |user|
        policy.members.create!(
          repo_id: @repo.id,
          user:,
          permission_type:
        )
      end
    end
  end

  def resolve_branch_protection_users(value)
    parse_list(value).map do |identity|
      user = if identity.match?(/\A\d+\z/)
               User.find_by(id: identity)
             else
               User.find_by_username(identity)
             end
      raise ArgumentError, t('repos.settings.branch_protection.user_not_found', user: identity) unless user

      user
    end.uniq
  end

  def branch_protection_policy_params
    params.require(:branch_protection_policy).permit(
      :name, :state, :push_permission, :merge_permission,
      :required_approval_count,
      :required_status_check_contexts, :require_pull_request,
      :require_status_checks, :strict_status_checks,
      :require_code_owner_review, :require_all_conversations_resolved,
      :target_type, :pattern, :exclude_branches, :readonly_branches,
      :unprotected_branches, :reviewer_members, :maintainer_members,
      :pusher_members, :merger_members, :bypasser_members
    )
  end

  def branch_protection_form_values(policy)
    {
      required_status_check_contexts: Array(policy.required_status_check_contexts).join(', '),
      exclude_branches: exception_names(policy, 'exclude'),
      readonly_branches: exception_names(policy, 'readonly'),
      unprotected_branches: exception_names(policy, 'unprotected'),
      reviewer_members: member_preselect(policy, 'reviewer'),
      maintainer_members: member_preselect(policy, 'maintainer'),
      pusher_members: member_preselect(policy, 'pusher'),
      merger_members: member_preselect(policy, 'merger'),
      bypasser_members: member_preselect(policy, 'bypasser')
    }
  end

  def branch_protection_form_values_from_params(attrs)
    {
      required_status_check_contexts: attrs[:required_status_check_contexts],
      exclude_branches: attrs[:exclude_branches],
      readonly_branches: attrs[:readonly_branches],
      unprotected_branches: attrs[:unprotected_branches],
      reviewer_members: member_preselect_from_param(attrs[:reviewer_members]),
      maintainer_members: member_preselect_from_param(attrs[:maintainer_members]),
      pusher_members: member_preselect_from_param(attrs[:pusher_members]),
      merger_members: member_preselect_from_param(attrs[:merger_members]),
      bypasser_members: member_preselect_from_param(attrs[:bypasser_members])
    }
  end

  def exception_names(policy, exception_type)
    policy.exceptions.select { |exception| exception.exception_type == exception_type }
          .map(&:branch_name).join(', ')
  end

  # Preselected users for the user_dropdown_list partial ([{id, name, ...}]).
  def member_preselect(policy, permission_type)
    policy.members.select { |member| member.permission_type == permission_type }
          .filter_map(&:user).map { |user| lean_user(user) }
  end

  # Re-render after a validation error: the form submits comma-separated ids.
  def member_preselect_from_param(value)
    ids = parse_list(value).grep(/\A\d+\z/)
    User.where(id: ids).map { |user| lean_user(user) }
  end

  def lean_user(user)
    display_name = user.name.presence || user.username
    { id: user.id, name: display_name, avatar_url: user.avatar_url,
      avatar_color: helpers.ui_avatar_color(display_name) }
  end

  def parse_list(value)
    value.to_s.split(/[\n,]/).map(&:strip).reject(&:blank?)
  end

  def boolean_param(value)
    ActiveModel::Type::Boolean.new.cast(value)
  end
end
