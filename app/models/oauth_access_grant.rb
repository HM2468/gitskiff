# == Schema Information
#
# Table name: oauth_access_grants(OAuth access grants)
#
#  id                    :integer          not null, primary key
#  code_challenge        :string
#  code_challenge_method :string
#  expires_in            :integer          not null
#  redirect_uri          :text             not null
#  resource              :string
#  revoked_at            :datetime
#  scopes                :string
#  token                 :string           not null
#  created_at            :datetime         not null
#  application_id        :integer          not null
#  resource_owner_id     :integer          not null
#
# Indexes
#
#  idx_oauth_grant_app_owner  (application_id,resource_owner_id)
#  idx_owner_id               (resource_owner_id)
#  uq_oauth_grant_token       (token) UNIQUE
#

# Doorkeeper authorization code (config access_grant_class); :application
# comes from Doorkeeper
class OauthAccessGrant < Doorkeeper::AccessGrant
  belongs_to :user, class_name: 'User', foreign_key: 'resource_owner_id'

  def self.revoke_all_for(application_id, resource_owner, clock = Time)
    where(application_id:,
          resource_owner_id: resource_owner.id,
          revoked_at: nil).
    update_all(revoked_at: clock.now.utc)
  end
end
