# frozen_string_literal: true

# POST /api/v1/internal/authorize/* — access-control checks called by gitgate
# (SSH/HTTP git gateway) and gitaly-hooks before allowing a git operation.
class Api::V1::Internal::AuthorizeController < Api::V1::Internal::BaseController
  # POST /api/v1/internal/authorize/access
  def access
    return unless required_params!(:pwn, :action)

    request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= current_user&.username

    result = GitApi::AccessService.new(
      params[:pwn],
      # params[:action] is the reserved routing param ("access") and
      # shadows the body's action field — read the raw body params instead
      action: request.request_parameters[:action],
      username: params[:username],
      passwd: params[:password],
      key_id: params[:kid],
      src: params[:src],
      user: current_user,
      is_info: params[:is_info],
      request:
    ).call

    render_git_api_result(result)
  end

  # POST /api/v1/internal/authorize/raw
  def raw
    return unless required_params!(:pwn, :action)

    request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= current_user&.username

    result = GitApi::RawService.new(
      params[:pwn],
      # `:action` is also the Rails route parameter (`raw`), so read the
      # submitted operation from the JSON body as the access endpoint does.
      action: request.request_parameters[:action],
      src: params[:src],
      referer: params[:referer],
      ref_with_path: params[:ref_with_path],
      client_user_agent: params[:client_user_agent],
      user: current_user
    ).call

    render_git_api_result(result)
  end

  # POST /api/v1/internal/authorize/hook
  # PreReceive hook check — only the git-receive-pack pre-receive (or update) hook calls this.
  # Params: key_id/user_id (mutually exclusive), pwn (repo path), refs/branches, tags,
  # protocol ("web" lets a merge into a protected branch pass, as in /allowed)
  def hook
    body = JSON.parse(request.body.read)
    result = GitApi::PreReceiveService.new(
      body['pwn'] || body['repo'],
      key_id: body['kid'] || body['key_id'],
      user_id: body['uid'] || body['user_id'],
      branches: body['branches'] || body['refs'],
      tags: body['tags'],
      protocol: body['protocol'],
      request:
    ).call

    render_git_api_result(result)
  end

  # POST /api/v1/internal/authorize/hkupdate — update hook only
  def hkupdate
    body = JSON.parse(request.body.read)
    result = GitApi::UpdateService.new(
      body['pwn'],
      user_id: body['user_id'] || body['uid'],
      key_id: body['key_id'] || body['kid'],
      branch: body['branch'],
      request:
    ).call

    render_git_api_result(result)
  end

  # POST /api/v1/internal/authorize/subversion
  def subversion
    body = JSON.parse(request.body.read)
    result = GitApi::SubversionService.new(
      body['pwn'],
      username: body['username'],
      passwd: body['password'],
      user_id: body['uid'],
      branch: body['branch'],
      src: request.headers['X-Forwarded-For'] || request.ip,
      request:
    ).call

    render_git_api_result(result)
  end

  # POST /api/v1/internal/authorize/user_can_push_branches
  # Batch push-permission check backed by BranchProtectionPolicy.
  # Params: pwn (repo path), user_id/uid, branches (array of branch names).
  # Returns: { branches: { "<branch>": true/false } }
  def user_can_push_branches
    body = JSON.parse(request.body.read)
    repo = Repo.find_with_namespace(body['pwn'] || body['repo'])
    return render_error('Repo not found', :not_found) unless repo

    user = User.find_by(id: body['user_id'] || body['uid'])
    return render_error('User not found', :not_found) unless user

    branches = Array(body['branches']).map(&:to_s).reject(&:blank?)
    results = branches.index_with { |branch_name| repo.allow_push?(user, branch_name) }

    render json: { branches: results }
  end
end
