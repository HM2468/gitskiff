# frozen_string_literal: true

# GET/POST /api/v1/internal/{verbose,authorized_keys,discover,discover_key} —
# resolves an SSH key (id or fingerprint) to the key/user info needed by
# gitgate to authenticate an incoming SSH connection.
class Api::V1::Internal::KeysController < Api::V1::Internal::BaseController
  # GET /api/v1/internal/verbose — find key type (DeployKey?) and owner username
  def verbose
    key = Key.find_by(id: params[:key_id] || params[:kid])
    return not_found if key.blank?

    deploykey = key.is_a?(DeployKey)
    result = { deploykey: }
    result[:name] = key.user.name unless deploykey
    render json: result
  end

  # GET /api/v1/internal/authorized_keys — find key by fingerprint. A blocked
  # user's key still resolves on purpose: authorize/access refuses the
  # session next with an "account blocked" message, where refusing the key
  # here would only show the client "Permission denied (publickey)".
  def authorized_keys
    fingerprint = params[:fingerprint]
    return render_error('Authorization request format is incorrect. miss fingerprint', :not_found) if fingerprint.blank?

    fp = fingerprint.sub(/\ASHA256:/, '')
    key = Key.find_by(sha256_fingerprint: fp)
    return not_found if key.blank?

    key_type = key.is_a?(DeployKey) ? 1 : 0
    result = { key: key.key, id: key.id, type: key_type }
    if key_type.zero?
      result.merge!(uid: key.user_id, name: key.user.name, username: key.user.username)
      request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= key.user.username
    end
    render json: result
  end

  # GET /api/v1/internal/discover — discover user by ssh key
  def discover
    key = Key.find_by(id: params[:key_id] || params[:kid])
    return not_found if key.blank?

    user = key.user unless key.is_a?(DeployKey)
    if user.present?
      request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= user.username
    end

    render json: user.present? ? { name: user.name, username: user.username } : {}
  end

  # POST /api/v1/internal/discover_key — find key by fingerprint or raw key content
  def discover_key
    if (fingerprint = params[:fingerprint])
      return not_found unless fingerprint.start_with?('SHA256:')

      key = Key.find_by(sha256_fingerprint: fingerprint[7..])
      return not_found if key.blank?

      return render json: ssh_key_json(key)
    end

    return not_found if params[:key].nil? || params[:key].size < 20

    key = Key.where('keys.key LIKE :query', query: "#{params[:key]}%").first
    return not_found unless key && key.key.split(' ')[1] == params[:key].split(' ')[1]

    begin
      key_arr = params[:key].split
      new_way_result = Key.find_by_key_content_and_key_type(key_arr[1], key_arr[0])

      if new_way_result.blank? || key.id != new_way_result.id
        Gitskiff::AppLogger.error(
          "New authentication method mismatch: old_way_key_id: #{key.id}, new_way_key_id: #{new_way_result&.id}"
        )
      end
    rescue => e
      Gitskiff::AppLogger.error("error-in-api-discover-key: #{e} key-id: #{key.id}")
    end

    render json: ssh_key_json(key)
  end

  private

  def ssh_key_json(key)
    { id: key.id, title: key.title, key: key.key, created_at: key.created_at }
  end
end
