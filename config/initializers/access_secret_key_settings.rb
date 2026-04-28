# frozen_string_literal: true

class AccessSecretKeySettings < Settingslogic
  source "#{Rails.root}/config/access_secret_key.yml"
  namespace Rails.env
end
