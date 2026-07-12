# frozen_string_literal: true

module Auth
  # Validates an email address against a set of caller-specified rules.
  #
  # Returns a ServiceResponse instead of the legacy [invalid_bool, message] tuple.
  # success payload is empty; error payload carries :message for the caller.
  #
  # Options hash (opt):
  #   :old_email    — when present, enables the "cannot be same" check
  #   :check_exist  — when present, validates the email MUST already exist
  #   :from_new_team — 'true' enables the team-signup "already exists" HTML message
  #   :html_safe    — 'true' enables the standard signup "already exists" HTML message
  #
  # Usage:
  #   result = Auth::EmailVerifyService.new(email, old_email: current_user.email).call
  #   result.success?       # => true / false
  #   result.message        # => nil or human-readable error string
  class EmailVerifyService < Service::Base
    def initialize(email, opt = {})
      @email = email
      @opt   = opt
    end

    def call
      if @email.blank?
        return error(blank_message)
      end

      unless Gitskiff::Regex.email_regex =~ @email
        return error(I18n.t('auth.email_verify.invalid_format'))
      end

      if @opt[:old_email] == @email
        return error(I18n.t('auth.email_verify.same_as_old'))
      end

      check_existence
    end

    private

    def blank_message
      @opt[:old_email].nil? ? I18n.t('auth.email_verify.blank') : I18n.t('auth.email_verify.new_email_blank')
    end

    def check_existence
      exists = Email.whole.exists?(email: Email.normalize(@email))

      if @opt[:check_exist].present?
        exists ? success : error(I18n.t('auth.email_verify.not_found'))
      elsif @opt[:from_new_team] == 'true'
        exists ? error(already_taken_html(new_teams_path)) : success
      elsif @opt[:html_safe] == 'true'
        exists ? error(already_taken_html) : success
      else
        exists ? error(I18n.t('auth.email_verify.already_registered')) : success
      end
    end

    # Build the "already taken" message that includes a login link.
    # Keeping HTML generation here avoids view helpers leaking into upstream callers;
    # the message is marked html_safe by the view layer.
    def already_taken_html(redirect_path = nil)
      login_url = redirect_path \
        ? new_user_session_path(redirect_to_url: redirect_path, 'user[login]' => @email)
        : new_user_session_path('user[login]' => @email)
      I18n.t('auth.email_verify.already_taken_html', url: login_url)
    end
  end
end

# Backward-compatibility alias — Email model still calls EmailVerifyService.new(...).call.
# Remove after that call site is updated.
EmailVerifyService = Auth::EmailVerifyService
