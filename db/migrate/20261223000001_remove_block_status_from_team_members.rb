# frozen_string_literal: true

# team_members.block_status (four block reasons: admin_blocked,
# password_expired, login_attempts_exceeded, suspicious_login) and expired_at
# were never written — a member is blocked through active alone — and the enum
# plus the auto-revive branch that read them (TeamMember.active_member) are
# gone from the model.
class RemoveBlockStatusFromTeamMembers < ActiveRecord::Migration[8.1]
  def change
    remove_index :team_members, %i[expired_at auth_source], name: :idx_team_members_expired_at_auth_source
    remove_column :team_members, :block_status, :string
    remove_column :team_members, :expired_at, :datetime, precision: nil
  end
end
