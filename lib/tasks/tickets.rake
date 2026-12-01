# frozen_string_literal: true

namespace :tickets do
  # Links the commits pushed before a repository's Link Tickets from Commit
  # Messages switch was turned on (Tickets::CommitPrefixLinker#backfill).
  #   bin/rails 'tickets:link_commit_prefixes[team/repo]'   one repository
  #   bin/rails tickets:link_commit_prefixes                every switched-on team repository
  desc 'Link already pushed "[ISSUE-12] …" commits to their tickets'
  task :link_commit_prefixes, [ :repo_path ] => :environment do |_task, args|
    repos = if args[:repo_path].present?
              [ Repo.find_with_namespace(args[:repo_path]) || abort("No repository #{args[:repo_path]}") ]
            else
              Repo.where('team_id > 0').select(&:commit_ticket_link_enabled?)
            end

    repos.each do |repo|
      linker = Tickets::CommitPrefixLinker.new(repo)
      next puts("#{repo.path_with_namespace}: switch off, skipped") unless linker.enabled?

      puts "#{repo.path_with_namespace}: #{linker.backfill} commit(s) linked"
    end
  end
end
