# frozen_string_literal: true

module Admin
  # Instance-wide settings applied without a restart (SystemSetting): one card
  # per SystemSetting::Registry section. Saving creates or updates the section
  # row; restoring the default empties its value, falling back to settings.yml.
  class SystemSettingsController < BaseController
    TEST_MAIL_TIMEOUT = 10 # seconds

    before_action :set_section, only: %i[update destroy]

    def index
      load_records
    end

    def update
      setting = SystemSetting.find_or_initialize_by(key: @section.key.to_s)
      setting.assign_form(form_params)
      changed = changed_keys(setting)

      if setting.save
        Rails.logger.info("[system_settings] #{@section.key} updated by #{current_user.username}: #{changed.join(', ')}")
        redirect_to return_path, notice: t('admin.system_settings.flash.saved', section: section_title)
      else
        load_records(setting)
        render_invalid
      end
    end

    def destroy
      SystemSetting.find_by(key: @section.key.to_s)&.update!(value: {})
      Rails.logger.info("[system_settings] #{@section.key} reset to default by #{current_user.username}")
      redirect_to admin_system_settings_path(anchor: @section.key), notice: t('admin.system_settings.flash.reset', section: section_title)
    end

    # Sends a mail to the current admin with the values in the form, saved or
    # not, so SMTP settings can be checked before they go live
    def test_mail
      @section = SystemSetting::Registry.fetch(:mail)
      setting = SystemSetting.find_or_initialize_by(key: 'mail')
      setting.assign_form(form_params)
      load_records(setting)

      return render_invalid unless setting.valid?

      # Shown inside the mail card: an SMTP error is too long for a fading flash
      @test_mail_result =
        begin
          deliver_test_mail(setting.effective_values)
          { ok: true, message: t('admin.system_settings.test_mail.sent', email: current_user.email) }
        rescue StandardError => e
          Rails.logger.warn("[system_settings] test mail failed: #{e.class}: #{e.message}")
          { ok: false, message: t('admin.system_settings.test_mail.failed', error: "#{e.class}: #{e.message}".truncate(500)) }
        end
      render :index
    end

    private

    def set_section
      @section = SystemSetting::Registry.find(params[:key])
      render_404 unless @section
    end

    def render_invalid
      flash.now[:alert] = t('admin.system_settings.flash.invalid', section: section_title)
      render :index, status: :unprocessable_entity
    end

    def form_params
      params.fetch(:setting, {}).permit(:enabled, :config)
    end

    # Unsaved (or failed) form state replaces the stored row of its section
    def load_records(override = nil)
      stored = SystemSetting.where(key: SystemSetting::Registry.keys).index_by(&:key)
      @records = SystemSetting::Registry.sections.to_h do |section|
        key = section.key.to_s
        [ section.key, (override if override&.key == key) || stored[key] || SystemSetting.new(key:) ]
      end
    end

    def deliver_test_mail(values)
      message = Mail.new(
        from:    values['from'],
        to:      current_user.email,
        subject: t('admin.system_settings.test_mail.subject', site: SystemSetting.get(:general, :site_name)),
        body:    t('admin.system_settings.test_mail.body', user: current_user.username)
      )
      message.charset = 'UTF-8'
      message.delivery_method(:smtp, SystemSetting.smtp_settings_from(values)
                                       .merge(open_timeout: TEST_MAIL_TIMEOUT, read_timeout: TEST_MAIL_TIMEOUT))
      message.deliver!
    end

    # Value keys the form changes, for the log (never the values themselves)
    def changed_keys(setting)
      before = setting.value_was || {}
      (before.keys | setting.value.keys).reject { |name| before[name] == setting.value[name] }
    end

    def section_title = t("admin.system_settings.sections.#{@section.key}.title")

    # The sign-up switch on the user list posts here too and returns there
    def return_path
      params[:return_to] == 'users' ? admin_users_path : admin_system_settings_path(anchor: @section.key)
    end
  end
end
