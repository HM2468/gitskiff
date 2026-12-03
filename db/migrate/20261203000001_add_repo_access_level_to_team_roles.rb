# frozen_string_literal: true

# A team role holds one repository tier: repo_access_level is one of the six
# RepoMember levels (Repo Denier 0, Repo Viewer 10 … Repo Owner 50). It replaces the per-action
# repository bits of permissions_2[0–31], which are retired here and must
# never be reused.
#
# Not reversible in full: the level is derived from the bits and the bits are
# then cleared, so the individual bits (create / destroy / webhook / deploy_key
# / lfs…) cannot be restored from the level. Rolling back removes the column
# and leaves permissions_2 with its low 32 bits zeroed; restore them from a
# backup if the old bits are needed again.
class AddRepoAccessLevelToTeamRoles < ActiveRecord::Migration[8.1]
  def up
    add_column :team_roles, :repo_access_level, :integer, null: false, default: 0

    # Same derivation TeamRole#repo_access_level used so far
    execute <<~SQL
      UPDATE team_roles
      SET repo_access_level = CASE
        WHEN (permissions_2 & (1 << 19)) > 0 THEN 40
        WHEN (permissions_2 & (1 << 18)) > 0 THEN 30
        WHEN (permissions_2 & ((1 << 1) | (1 << 17))) > 0 THEN 20
        WHEN (permissions_2 & ((1 << 0) | (1 << 16))) > 0 THEN 10
        ELSE 0
      END
    SQL

    # The builtin Owner holds the top level (its bits alone derive Admin)
    execute <<~SQL
      UPDATE team_roles SET repo_access_level = 50 WHERE ident = 'owner' AND team_id IS NULL
    SQL

    # Retire the repository bits (9–15 / 25–31 were never used)
    execute <<~SQL
      UPDATE team_roles SET permissions_2 = permissions_2 & ~(4294967295::bigint)
    SQL
  end

  def down
    remove_column :team_roles, :repo_access_level
  end
end
