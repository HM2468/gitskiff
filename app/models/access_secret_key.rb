# frozen_string_literal: true

# == Schema Information
#
# Table name: access_secret_keys(API authentication secret keys)
#
#  id            :integer          not null, primary key
#  app_key       :string(191)      not null
#  failed_count  :integer          default(0)
#  private_key   :text
#  public_key    :text
#  succeed_count :integer          default(0)
#  created_at    :datetime
#  updated_at    :datetime
#
# Indexes
#
#  index_access_secret_keys_on_app_key  (app_key) UNIQUE
#

class AccessSecretKey < ActiveRecord::Base
  GITSKIFF_UMS_KEY = 'gitskiff-ums'
  GITSKIFF_UMS_REMOTE = '_gitskiff_ums_remote'
  GITSKIFF_POLICY_KEY = 'gitskiff-policy'

  def self.find_by(app_key: nil)
    return if app_key.blank?
    access_secret_key = AccessSecretKeySettings[app_key]
    return unless access_secret_key
    Hashie::Mash.new(access_secret_key)
  end

  def self.create!(app_key:, private_key:, public_key:)
    raw = ERB.new(File.read(AccessSecretKeySettings.source)).result
    access_secret_keys = YAML.safe_load(raw, aliases: true)
    access_secret_keys[Rails.env] ||= {}
    access_secret_keys[Rails.env][app_key] ||= {}
    access_secret_keys[Rails.env][app_key]['public_key'] = public_key
    access_secret_keys[Rails.env][app_key]['private_key'] = private_key
    yaml_content = YAML.dump(access_secret_keys)
    File.write(AccessSecretKeySettings.source, yaml_content, mode: 'w')
    AccessSecretKeySettings.reload!
    Hashie::Mash.new(access_secret_keys[Rails.env][app_key])
  end
end
