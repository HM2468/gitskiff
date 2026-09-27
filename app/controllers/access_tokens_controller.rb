# frozen_string_literal: true

# Personal access tokens under /:namespace/settings/access_tokens. The raw
# token exists only in the create response: it is rendered once and never
# stored, so create renders the page instead of redirecting.
class AccessTokensController < ApplicationController
  layout 'profile_settings'

  before_action :authenticate_user!
  before_action { @sidebar_tab = 'settings' }

  def index
    @token = PersonalAccessToken.new
    load_tokens
  end

  def create
    @token = current_user.personal_access_tokens.build(
      name:   token_params[:name],
      scopes: PersonalAccessToken.scopes_from_matrix(token_params[:scopes]),
      expiry: token_params[:expiry]
    )

    if @token.save
      Gitskiff::DangerOperationLogger.info("user #{current_user.id} created personal access token #{@token.id} (#{@token.scopes.join(' ')})")
      @raw_token = @token.raw_token
      @token = PersonalAccessToken.new
      flash.now[:notice] = t('profiles.access_tokens.created')
      load_tokens
      render :index
    else
      load_tokens
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    token = current_user.personal_access_tokens.find_by(id: params[:id])
    if token
      token.revoke!
      Gitskiff::DangerOperationLogger.info("user #{current_user.id} revoked personal access token #{token.id}")
      flash[:notice] = t('profiles.access_tokens.revoked')
    else
      flash[:alert] = t('profiles.access_tokens.not_found')
    end
    redirect_to profile_access_tokens_path(namespace: current_user.username)
  end

  private

  def load_tokens
    @tokens = current_user.personal_access_tokens.ordered
  end

  def token_params
    params.fetch(:personal_access_token, {}).permit(:name, :expiry, scopes: PersonalAccessToken::RESOURCES)
  end
end
