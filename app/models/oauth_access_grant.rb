# == Schema Information
#
# Table name: oauth_access_grants(OAuth access grants)
#
#  id                :integer          not null, primary key
#  expires_in        :integer          not null
#  redirect_uri      :text             not null
#  revoked_at        :datetime
#  scopes            :string(191)
#  token             :string(191)      not null
#  created_at        :datetime         not null
#  application_id    :integer          not null
#  resource_owner_id :integer          not null
#
# Indexes
#
#  idx_owner_id                                (resource_owner_id)
#  index_oauth_access_grants_on_app_and_owner  (application_id,resource_owner_id)
#  index_oauth_access_grants_on_token          (token) UNIQUE
#

class OauthAccessGrant < Doorkeeper::AccessGrant
  belongs_to :user, class_name: 'User', foreign_key: 'resource_owner_id'
  belongs_to :application, class_name: 'OauthApplication', foreign_key: :application_id

  def self.revoke_all_for(application_id, resource_owner, clock = Time)
    where(application_id:,
          resource_owner_id: resource_owner.id,
          revoked_at: nil).
    update_all(revoked_at: clock.now.utc)
  end
end
