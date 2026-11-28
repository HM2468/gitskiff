# frozen_string_literal: true

# Commit history and creating commits. A commit is written through the same
# Repos::Filex::MultiService as the Web editor / uploads, so it gets the same
# checks: online editing enabled, push access to the branch (branch protection),
# read-only paths, stale edits (last_commit_id) and the repo push rules.
class Api::V2::Repos::CommitsController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'
  requires_scope 'repo:write', only: :create

  ACTIONS     = %w[create update move delete chmod].freeze
  ENCODINGS   = %w[text base64].freeze
  MAX_ACTIONS = 100

  # Invalid action entry (message = the details key, e.g. "actions[0].file_path")
  InvalidAction = Class.new(StandardError)

  rescue_from InvalidAction, with: ->(e) { validation_failed("#{e.message} is invalid", { e.message => [ 'is invalid' ] }) }

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/commits?ref=&path=&author=&since=&until=
  def index
    page     = [ params[:page].to_i, DEFAULT_PAGE ].max
    per_page = clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    result   = Repos::Commits::ListService.new(
      @repo, current_user,
      **params.permit(:ref, :path, :author, :since, :until).to_h.symbolize_keys, page:, per_page:
    ).call

    # Gitaly already returns the requested page
    commits = result.payload[:commits]
    set_pagination_headers(Kaminari.paginate_array(commits, total_count: result.payload[:total_count]).page(page).per(per_page))
    render_resource(commits, as: :commit)
  end

  def graph
    result = Repos::Commits::GraphService.new(@repo, current_user, ref: params[:ref], cursor: params[:cursor]).call
    return render_service_error(result) unless result.success?

    render json: result.payload
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/commits/:sha
  def show
    commit = @repo.repository.commit(params[:sha])
    return not_found unless commit

    body = serialize(commit, as: :commit).to_h
    body['files'] = serialize(commit.diffs(@repo, expanded: true).diff_files.to_a, as: :diff_file).to_h
    render json: body
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/commits
  #   { branch, message, actions: [{ action, file_path, previous_path, content,
  #     encoding, last_commit_id, execute_filemode }] }
  # branch:  existing branch to commit to (create branches with POST /branches)
  # message: commit message
  # actions: file changes applied in order in one commit, see #commit_action
  def create
    return unless authorize_repo!(:push_code)

    missing = %i[branch message].select { |k| params[k].to_s.strip.blank? }
    return validation_failed("#{missing.join(', ')} is required", missing.index_with { [ 'is missing' ] }) if missing.any?

    result = Repos::Filex::MultiService.new(@repo, current_user, {
      branch_name:    params[:branch].to_s.strip,
      commit_message: params[:message].to_s,
      actions:        commit_actions,
      remote_ip:      request.remote_ip
    }).call
    return render_service_error(result) unless result.success?

    commit = result.payload[:result] && @repo.repository.commit(result.payload[:result])
    return validation_failed('The commit changes nothing') unless commit

    render_created(commit, as: :commit,
                           location: api_v2_repo_commit_url(params[:namespace_path], params[:repo_path], commit.id))
  end

  private

  def commit_actions
    list = params[:actions]
    raise InvalidAction, 'actions' unless list.is_a?(Array) && list.any? && list.size <= MAX_ACTIONS

    list.each_with_index.map { |raw, i| commit_action(raw, "actions[#{i}]") }
  end

  # One action entry, validated into a MultiService action:
  #   action           create / update / move / delete / chmod
  #   file_path        path of the file in the repository (required)
  #   previous_path    source path of a move (required for move)
  #   content          new file content (required for create / update, optional
  #                    for move)
  #   encoding         encoding of content: text (default) or base64 (binary files)
  #   last_commit_id   optional optimistic lock: sha of the commit the caller last
  #                    saw the file at; when the file changed since, the commit
  #                    is rejected with 409. Omit it to overwrite unconditionally
  #   execute_filemode executable bit (required for chmod)
  def commit_action(raw, key)
    raise InvalidAction, key unless raw.is_a?(ActionController::Parameters)

    action = raw[:action].to_s
    raise InvalidAction, "#{key}.action" unless ACTIONS.include?(action)

    file_path = string_field(raw, :file_path, key, required: true)
    previous_path = string_field(raw, :previous_path, key, required: action == 'move')
    content = string_field(raw, :content, key, required: %w[create update].include?(action))
    encoding = raw[:encoding].presence || 'text'
    raise InvalidAction, "#{key}.encoding" unless ENCODINGS.include?(encoding)

    entry = { action:, file_path:, previous_path:, content:, encoding:,
              last_commit_id: string_field(raw, :last_commit_id, key) }.compact
    if action == 'chmod'
      raise InvalidAction, "#{key}.execute_filemode" unless [ true, false ].include?(raw[:execute_filemode])

      entry[:execute_filemode] = raw[:execute_filemode]
    end
    entry
  end

  # A string value of an action entry; nil when absent and optional
  def string_field(raw, name, key, required: false)
    value = raw[name]
    return nil if value.nil? && !required
    raise InvalidAction, "#{key}.#{name}" unless value.is_a?(String) && (value.present? || name == :content)

    value
  end
end
