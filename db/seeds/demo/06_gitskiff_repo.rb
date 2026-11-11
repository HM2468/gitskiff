# Demo repository demo-team/gitskiff: empty (no README, no commits), created
# by the team owner demo-alice, ready for a first push. The local Jenkins of
# bin/dev --ci checks it out by default (lib/tasks/ci_seed.rake,
# CI_SEED_REPO).
#
# Creating the git repository needs Gitaly, which may still be starting
# while db:migrate runs, so this runs with the knowledge-base documents after
# Puma boots (Seeder::DemoKnowledgeBase), which retries on an error. A rerun
# skips an existing repo, also one a user emptied or renamed into this path.

puts '==> Seeding demo repository...'

repo_path = 'gitskiff'
team  = DemoSeed.team
alice = DemoSeed.users['demo-alice']
raise 'the demo team or its owner is missing' if team.nil? || alice.nil?

if team.repos.exists?(path: repo_path)
  DemoSeed.log "skipped (#{team.path}/#{repo_path} exists)"
else
  params = { repo: { name: repo_path, path: repo_path, namespace_path: team.namespace.complete_path,
                     visibility: 'private' },
             readme: 0 }
  repo = Repos::CreateService.new(alice, params).create
  raise "creating #{team.path}/#{repo_path} failed: #{repo.errors.full_messages.to_sentence}" unless repo.persisted?

  DemoSeed.log "created #{repo.path_with_namespace} (empty)"
end
