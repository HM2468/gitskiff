# frozen_string_literal: true

# Demo-video data, pull requests: open twenty pull requests in
# demo-team/gitskiff, one per numbered branch pair source-NN-<sha> →
# target-NN-<sha>, four per demo member; each author then asks two of the
# other members for a review and adds a second label, the two updates the
# pull request page's pickers send, so both appear in its activity
# (Seeder::DemoPullRequests).
#
#   bin/rails demo:create_pull_requests
#
# The branches are pushed beforehand (`git push gs <branch>`); the pairs
# are read from the repository, so only the numbers in the two names have
# to match. The reviewers come from the authors who may review the
# repository — never the author of the pull request — and the second label
# from the repository's other labels; both draws are seeded, so the plan
# DRY_RUN=1 prints is what the run does. Idempotent: a pair that already has
# a pull request, open or not, is skipped. Needs Gitaly, so the dev stack
# runs; each opening publishes the same events as the web UI —
# pull_request.created, the review requests, pull_request.label_updated —
# so inbox rows and Mailpit mail follow. The application has no pull request
# deletion, so there is no undo: DRY_RUN=1 prints the plan and opens nothing.
#
#   DEMO_PR_REPO    team/repository path (default demo-team/gitskiff)
#   DEMO_PR_USERS   comma-separated authors in numbering order, four pairs
#                   each (default demo-dave,demo-carol,demo-bob,demo-eve,demo-alice)
#   DRY_RUN         set to 1 to print the plan without opening anything

namespace :demo do
  desc 'Open twenty demo pull requests in demo-team/gitskiff, one per numbered source-NN / target-NN branch pair'
  task create_pull_requests: :environment do
    repo_path = ENV['DEMO_PR_REPO'].presence || "#{Seeder::DemoPullRequests::TEAM_PATH}/#{Seeder::DemoPullRequests::REPO_PATH}"
    team_path, repo_name = repo_path.split('/', 2)
    repo = Team.find_by(path: team_path)&.repos&.find_by(path: repo_name)
    abort "repository #{repo_path} not found (DEMO_PR_REPO)" unless repo

    names   = (ENV['DEMO_PR_USERS'].presence || Seeder::DemoPullRequests::DEFAULT_AUTHORS.join(',')).split(',').map(&:strip).reject(&:blank?)
    users   = User.where(username: names).index_by(&:username)
    missing = names.reject { |name| users.key?(name) }
    abort "user(s) not found: #{missing.join(', ')} — run `bin/rails seeder:demo` first" if missing.any?

    authors = names.map { |name| users[name] }
    # Who may be asked for a review: Repo Developer and above (RepoPolicy#review!)
    reviewers = authors.select { |user| Pundit.policy(user, repo).review? }
    # A team repository's pull requests carry the team's labels, a personal repository's its own
    labels  = (repo.team_id.to_i.positive? ? repo.team : repo).labels.order(:id)
    seeder  = Seeder::DemoPullRequests.new(repo, authors, reviewers:, labels:)
    pairs   = seeder.plan
    abort "no numbered source-NN / target-NN branch pair on #{repo_path} — push the branches first" if pairs.empty?

    seeder.unpaired.each do |kind, branches|
      next if branches.empty?

      other = kind == :sources ? 'target' : 'source'
      puts "==> WARNING: #{branches.size} #{kind} branch(es) without a #{other} of the same number: #{branches.values.sort.join(', ')}"
    end

    # number => what the pair's pull request gets; a joined pair has none
    pending  = pairs.reject(&:existing)
    prepared = pending.to_h { |pair| [ pair.number, seeder.prepare(pair) ] }
    # One permission answer per author decides a line of the plan; false is an answer too
    may_open = Hash.new { |hash, user| hash[user] = Pundit.policy(user, repo).write_pull_request? }
    puts "==> #{repo.path_with_namespace}: #{pairs.size} numbered pair(s), #{pairs.size - pending.size} already joined by a pull request"
    puts "==> reviewers, the authors who may review the repository: #{reviewers.map(&:username).join(', ')}"
    puts "==> second label, drawn from: #{labels.map(&:name).join(', ')}"
    puts "==> WARNING: #{labels.size} label(s) only — a pull request with a label of its own gets no second one" if labels.size < 2
    pending.map(&:user).uniq.each do |author|
      pool = reviewers - [ author ]
      next if pool.size >= Seeder::DemoPullRequests::REVIEWERS_PER_PULL

      puts "==> WARNING: #{author.username}'s pull requests get at most #{pool.size} reviewer(s): only #{pool.map(&:username).join(', ')} of the others may review"
    end
    pairs.each do |pair|
      plan  = prepared[pair.number]
      state = if plan
                labels_of      = [ plan.label, plan.extra_label&.name ].compact.join(' + ')
                reviewers_of   = pair.reviewers.map(&:username).join(', ')
                "#{plan.commit_count} commits, label #{labels_of.presence || 'none'}, reviewers #{reviewers_of} — #{plan.title}"
              else
                "skip: #{pair.existing.state} !#{pair.existing.iid} joins the pair already"
              end
      puts "==> ##{format('%02d', pair.number)} #{pair.user.username}: #{pair.source} → #{pair.target}: #{state}" \
           "#{' (cannot open pull requests: waived for the demo)' unless may_open[pair.user]}"
    end

    if ENV['DRY_RUN'] == '1'
      puts '==> DRY_RUN=1: nothing opened'
      next
    end

    opened, failures = 0, []
    pairs.each do |pair|
      next unless prepared.key?(pair.number)

      plan        = prepared[pair.number]
      pull_request = seeder.open(pair, plan)
      number      = format('%02d', pair.number)
      if pull_request.persisted?
        opened += 1
        puts "==> ##{number} #{pair.user.username}: opened !#{pull_request.iid} #{pull_request.title} — " \
             "reviewers #{pair.reviewers.map(&:username).join(', ')}, + label #{plan.extra_label&.name || 'none'}"
        # The pull request is open; a failed update leaves it without that reviewer or label
        failures << "##{number} #{pair.user.username} opened !#{pull_request.iid} but: #{pull_request.errors.full_messages.to_sentence}" if pull_request.errors.any?
      else
        failures << "##{number} #{pair.user.username}: #{pull_request.errors.full_messages.to_sentence}"
      end
    end
    abort failures.join("\n") if failures.any?

    puts "==> #{opened} pull request(s) opened, #{pairs.size - pending.size} skipped"
  rescue ArgumentError => e
    abort e.message
  end
end
