# frozen_string_literal: true

# Webhook settings shared by repo settings (repo hooks) and team settings
# (team hooks, repo_id nil): CRUD, test sends, delivery history, redeliver.
# Views live in app/views/web_hooks/. A hook is edited in place on its show page:
# each section PATCHes only its own fields and gets JSON back.
#
# The including controller authorizes the actions and implements:
#   web_hook_scope        relation of the hooks it manages (also builds new ones;
#                         their repo_id decides repo vs team level)
#   web_hook_owner_attrs  extra attributes of a new hook, e.g. { team_id: }
#   web_hook_route_prefix route name prefix, e.g. 'repo_settings'
#   web_hook_route_args   leading route params, e.g. [namespace, repo_path]
module WebHookSettings
  extend ActiveSupport::Concern

  WEB_HOOK_ACTIONS = %i[web_hooks web_hook create_web_hook update_web_hook destroy_web_hook test_web_hook
                        web_hook_deliveries redeliver_web_hook].freeze

  # web_hook_path_for key → route name suffix, identical for every prefix
  WEB_HOOK_ROUTES = {
    index:      'web_hooks',
    create:     'create_web_hook',
    show:       'web_hook',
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

  # GET …/settings/web_hooks/:id
  def web_hook
    @web_hook = web_hook_scope.find(params[:id])
    @grouped_events = grouped_web_hook_events
  end

  # POST …/settings/web_hooks
  def create_web_hook
    @web_hook = web_hook_scope.build(web_hook_params.merge(web_hook_owner_attrs))
    @web_hook.creator   = current_user
    @web_hook.hook_type = 'custom'
    if @web_hook.save
      redirect_to web_hook_path_for(:show, @web_hook), notice: t('repos.settings.web_hooks.save_success')
    else
      redirect_to web_hook_path_for(:index), alert: @web_hook.errors.full_messages.first
    end
  end

  # PATCH …/settings/web_hooks/:id — JSON from the show page's inline editors
  def update_web_hook
    @web_hook = web_hook_scope.find(params[:id])
    attrs = web_hook_params
    # The stored secret is never echoed back to the form; blank means keep it
    attrs.delete(:auth_secret) if attrs[:auth_secret].blank?
    saved = @web_hook.update(attrs)
    message = if !saved
                @web_hook.errors.full_messages.first
              elsif attrs.keys == %w[title]
                # The show page's inline title editor saves the title alone
                t('repos.settings.web_hooks.title_update_success')
              else
                t('repos.settings.web_hooks.save_success')
              end
    respond_to do |format|
      format.json do
        if saved
          render json: { message:, active: @web_hook.active }
        else
          render json: { error: message }, status: :unprocessable_entity
        end
      end
      format.html { redirect_to web_hook_path_for(:show, @web_hook), (saved ? :notice : :alert) => message }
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
    @grouped_events = grouped_web_hook_events
  end

  # An unsaved hook of the scope carries its repo_id, hence its level; where(nil)
  # keeps it out of the association's loaded target
  def grouped_web_hook_events
    EventBus::Registry.grouped_for_ui(kind: :custom, level: web_hook_scope.where(nil).new.level)
  end

  def web_hook_params
    p = params.require(:web_hook).permit(
      :title, :url, :auth_type, :auth_header, :auth_secret, :description, :active,
      event_keys: [], event_filter: {},
      auth_config: WebHook::HMAC_DEFAULTS.keys, custom_headers: %i[name value]
    )
    # Forms that edit these lists always submit a blank entry, so a PATCH of other
    # fields leaves them alone while unchecking / removing everything still clears them
    p[:event_keys] = p[:event_keys].compact_blank if p.key?(:event_keys)
    # Treat unchecked active as false
    p[:active] = ActiveModel::Type::Boolean.new.cast(p[:active]) if p.key?(:active)
    p
  end
end
