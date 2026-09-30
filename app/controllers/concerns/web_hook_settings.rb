# frozen_string_literal: true

# Webhook settings shared by repo settings (repo hooks) and team settings
# (team hooks, repo_id nil): CRUD, test sends, delivery history, redeliver.
# Views live in app/views/web_hooks/.
#
# The including controller authorizes the actions and implements:
#   web_hook_scope        relation of the hooks it manages (also builds new ones;
#                         their repo_id decides repo vs team level)
#   web_hook_owner_attrs  extra attributes of a new hook, e.g. { team_id: }
#   web_hook_route_prefix route name prefix, e.g. 'repo_settings'
#   web_hook_route_args   leading route params, e.g. [namespace, repo_path]
module WebHookSettings
  extend ActiveSupport::Concern

  WEB_HOOK_ACTIONS = %i[web_hooks edit_web_hook create_web_hook update_web_hook destroy_web_hook test_web_hook
                        web_hook_deliveries redeliver_web_hook].freeze

  # web_hook_path_for key → route name suffix, identical for every prefix
  WEB_HOOK_ROUTES = {
    index:      'web_hooks',
    create:     'create_web_hook',
    edit:       'edit_web_hook',
    update:     'update_web_hook',
    destroy:    'destroy_web_hook',
    test:       'test_web_hook',
    deliveries: 'web_hook_deliveries',
    redeliver:  'redeliver_web_hook'
  }.freeze

  included do
    helper_method :web_hook_path_for
  end

  # GET …/settings/web_hooks
  def web_hooks
    load_web_hook_list
  end

  # GET …/settings/web_hooks/:id/edit
  def edit_web_hook
    @web_hook = web_hook_scope.find(params[:id])
    load_web_hook_list
    render :web_hooks
  end

  # POST …/settings/web_hooks
  def create_web_hook
    @web_hook = web_hook_scope.build(web_hook_params.merge(web_hook_owner_attrs))
    @web_hook.creator   = current_user
    @web_hook.hook_type = 'custom'
    if @web_hook.save
      flash[:notice] = t('repos.settings.web_hooks.save_success')
    else
      flash[:alert] = @web_hook.errors.full_messages.first
    end
    redirect_to web_hook_path_for(:index)
  end

  # PATCH …/settings/web_hooks/:id
  def update_web_hook
    @web_hook = web_hook_scope.find(params[:id])
    attrs = web_hook_params
    # The stored secret is never echoed back to the form; blank means keep it
    attrs.delete(:auth_secret) if attrs[:auth_secret].blank?
    if @web_hook.update(attrs)
      flash[:notice] = t('repos.settings.web_hooks.save_success')
      redirect_to web_hook_path_for(:index)
    else
      flash.now[:alert] = @web_hook.errors.full_messages.first
      load_web_hook_list
      render :web_hooks, status: :unprocessable_entity
    end
  end

  # DELETE …/settings/web_hooks/:id
  def destroy_web_hook
    web_hook_scope.find(params[:id]).destroy!
    flash[:notice] = t('repos.settings.web_hooks.delete_success')
    redirect_to web_hook_path_for(:index)
  end

  # POST …/settings/web_hooks/:id/test
  def test_web_hook
    hook = web_hook_scope.find(params[:id])
    EventBus::WebhookTestService.new(hook, event_key: params[:event_key]).call
    redirect_to web_hook_path_for(:deliveries, hook), notice: t('repos.settings.web_hooks.test_success')
  end

  # GET …/settings/web_hooks/:id/deliveries
  def web_hook_deliveries
    @hook = web_hook_scope.find(params[:id])
    @deliveries = @hook.deliveries.includes(:notify_event, :notify_logs).order(id: :desc)
                       .page(page_param).per(per_page_param(default: PageSizes::PAGE_SIZE_LG))
  end

  # POST …/settings/web_hooks/:id/deliveries/:delivery_id/redeliver
  def redeliver_web_hook
    hook = web_hook_scope.find(params[:id])
    EventBus::WebhookRedeliverService.new(hook.deliveries.find(params[:delivery_id])).call
    redirect_to web_hook_path_for(:deliveries, hook), notice: t('repos.settings.web_hooks.redeliver_success')
  end

  private

  def web_hook_path_for(action, hook = nil, **opts)
    send("#{web_hook_route_prefix}_#{WEB_HOOK_ROUTES.fetch(action)}_path", *web_hook_route_args, *[ hook ].compact, **opts)
  end

  def load_web_hook_list
    @web_hooks = web_hook_scope.order(created_at: :desc)
    # An unsaved hook of the scope carries its repo_id, hence its level; where(nil)
    # keeps it out of the association's loaded target
    @grouped_events = EventBus::Registry.grouped_for_ui(kind: :custom, level: web_hook_scope.where(nil).new.level)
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
end
