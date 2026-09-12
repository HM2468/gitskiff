namespace :data do
  desc 'Backfill repo_members owner records for existing repos (from repos.creator_id)'
  task backfill_repo_owners: :environment do
    ActiveRecord::Base.transaction do
      result = ActiveRecord::Base.connection.execute(<<~SQL)
        INSERT INTO repo_members (repo_id, user_id, access_level, created_at, updated_at)
        SELECT r.id, r.creator_id, #{RepoMember::OWNER}, NOW(), NOW()
        FROM repos r
        INNER JOIN users u ON u.id = r.creator_id
        WHERE r.creator_id IS NOT NULL
        ON CONFLICT (repo_id, user_id) DO UPDATE
          SET access_level = EXCLUDED.access_level,
              expires_at   = NULL,
              updated_at   = NOW()
          WHERE repo_members.access_level < EXCLUDED.access_level
      SQL
      puts "Backfilled #{result.cmd_tuples} owner memberships."

      orphans = ActiveRecord::Base.connection.execute(<<~SQL)
        SELECT r.id, r.path FROM repos r
        LEFT JOIN repo_members rm ON rm.repo_id = r.id AND rm.access_level = #{RepoMember::OWNER}
        WHERE rm.id IS NULL
      SQL
      if orphans.ntuples.positive?
        puts "WARNING: #{orphans.ntuples} repos still have no owner membership (missing/deleted creator):"
        orphans.each { |row| puts "  repo ##{row['id']} (#{row['path']})" }
      end
    end
  end
end
