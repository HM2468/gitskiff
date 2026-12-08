# frozen_string_literal: true

require 'zlib'

module Seeder
  # Twenty pull requests in demo-team/gitskiff for the demo recording: one
  # per numbered branch pair, source-NN-<sha> → target-NN-<sha>, four per
  # demo member, opened in numbering order so #NN is the pair NN on a
  # repository without pull requests yet. The branches are real main commits
  # pushed beforehand; this class reads the repository's branches, pairs them
  # by number and opens the pull requests through
  # Repos::PullRequests::CreateService, then has the author ask two of the
  # other members for a review and add a second label — the two updates the
  # pull request page's pickers send, so both appear in its activity as the
  # author's — with the inbox and email that brings
  # (bin/rails demo:create_pull_requests).
  #
  # Idempotent: a pair that already has a pull request, open or not, is
  # skipped. Nothing here deletes — the application has no pull request
  # deletion — so the rake task prints the plan first and DRY_RUN=1 stops
  # there.
  class DemoPullRequests
    TEAM_PATH          = 'demo-team'
    REPO_PATH          = 'gitskiff'
    BRANCH             = /\A(?<kind>source|target)-(?<number>\d{2,})-(?<sha>[0-9a-f]{7})\z/
    PER_AUTHOR         = 4
    REVIEWERS_PER_PULL = 2
    DEFAULT_AUTHORS    = %w[demo-dave demo-carol demo-bob demo-eve demo-alice].freeze
    LISTED_COMMITS     = 8
    LABELS             = %w[bug enhancement feature].freeze

    # Pair number => the pull request's title, label and opening summary.
    # The titles follow the commits each pair holds (every pair contains the
    # earlier ones); a pair without an entry takes its newest commit's title.
    PULLS = {
      1 => { title: 'Add Eve, a maintainer, to the demo seed', label: 'feature',
             summary: 'Adds demo-eve as a builtin Maintainer to the demo seed, so the demo team covers every team role, and takes the higher of a member\'s team role and repository member record wherever a repository level is decided.' },
      2 => { title: 'Use the seeded maintainer, demo-eve, in the integration tests', label: 'enhancement',
             summary: 'The maintainer integration tests no longer create a user and a team of their own: they run against the seeded demo-eve and demo-team, like the rest of the suite.' },
      3 => { title: 'Fix the test cases broken by the bound-ticket permission rules', label: 'bug',
             summary: 'Updates the test cases that still assumed the old ticket permission rules, so the suite is green again now that a bound ticket answers through its repository\'s access level.' },
      4 => { title: 'Fix the remaining test cases after the bound-ticket change', label: 'bug',
             summary: 'A second pass over the test cases the bound-ticket rules left behind: assertions that expected a team-role answer now follow the repository access level.' },
      5 => { title: 'Give every trashed repository its own trash path', label: 'bug',
             summary: 'A trashed repository gets a trash path of its own, so two deletions in the same namespace no longer collide, and clearing a repository expires its emptiness cache right away.' },
      6 => { title: 'Fix the clear-repository assertions and the ticket create service test', label: 'bug',
             summary: 'The clear-repository tests assert against the fresh state only, and the ticket create service test counts the fixture user\'s tickets alone, so other data in the database no longer skews them.' },
      7 => { title: 'Decide repository access by team role and move the roles reference into the user manual', label: 'feature',
             summary: 'Signing in is required for every page and anonymous Git access becomes a system setting. A repository creator\'s level derives from their team role: grants a team role now covers are marked, a member the team locks is a stranger to its repositories, the member list resets on transfer, and the no-access tier gets its name. The repository roles reference moves into the user manual with a tightened matrix.' },
      8 => { title: 'Give the user manual its own locale files', label: 'enhancement',
             summary: 'The user manual gets its own locale files, one per language, so manual texts stay out of the application\'s translation files.' },
      9 => { title: 'Add the product rules pages to the user manual', label: 'feature',
             summary: 'The product rules pages join the user manual: the explanations that used to sit on settings pages are now in one place every user can open.' },
      10 => { title: 'Point the source docs at their manual pages', label: 'enhancement',
              summary: 'The developer documents now name the user manual page that restates their rules, so a rule change is made in both places.' },
      11 => { title: 'Add the ticket states and types pages to the user manual and highlight its code blocks', label: 'enhancement',
              summary: 'Ticket states and ticket types join the user manual, and the manual\'s code blocks are highlighted by language like Markdown code everywhere else.' },
      12 => { title: 'Give the user manual the booklet icon and link the team role pages to it', label: 'enhancement',
              summary: 'The user manual takes the booklet icon in the personal namespace rail, and the team role pages link to it in a new tab.' },
      13 => { title: 'Remove the repository wiki and merge the personal namespace\'s list tiles into My resources', label: 'feature',
              summary: 'Repository wikis are removed — the knowledge base is the home of documents — and the unused `repos.type` column goes with the KnowledgeBase subclass. The personal namespace\'s list tiles merge into one My resources page, the header shows the viewer\'s repository role, team cards show the member count and your role, unread inbox dots turn red, and Turbo Stream requests count as navigational for Devise.' },
      14 => { title: 'Move the repository tabs into the header and lift the ref bar', label: 'feature',
              summary: 'The repository tabs move into the header bar and the ref bar is lifted above the content; the knowledge base storage doc is trimmed and indexed.' },
      15 => { title: 'Put the go-to-file search at the top of the file tree', label: 'enhancement',
              summary: 'The go-to-file search moves to the top of the file tree, where the eye lands first when a repository page opens.' },
      16 => { title: 'Restyle the repository header bar and add a My role column to the team repository list', label: 'feature',
              summary: 'The repository header bar is restyled, and the team\'s repository list gains a My role column and role filters.' },
      17 => { title: 'Make the open repository tab stand out on the header', label: 'enhancement',
              summary: 'The open repository tab gets a selected state of its own on the header bar, so the active page is visible at a glance.' },
      18 => { title: 'Give the compare page a landing that explains the comparison', label: 'feature',
              summary: 'The compare page opens on a landing that explains what is being compared and lists the refs to pick. The ref bar\'s counts put the number after the label, and the code pages\' tab bar gains a Files tab.' },
      19 => { title: 'Offer tags among the compare page\'s starting points too', label: 'feature',
              summary: 'Tags join branches as the compare page\'s starting points, and the landing\'s Chinese wording is settled with a quieter list caption.' },
      20 => { title: 'Fold the header and the ref bar away while a repository page is read', label: 'feature',
              summary: 'While a repository page is read, the header and the ref bar fold away on a downward scroll and return at the pane\'s top, giving the code the whole viewport. The code pages\' sub-tabs get an underline for their selected state, and the commit row\'s message card opens for a hidden body too.' }
    }.freeze

    # A pair's reviewers are the members asked to review its pull request, []
    # for a pair that already has one
    Pair     = Struct.new(:number, :source, :target, :user, :existing, :reviewers, keyword_init: true)
    # extra_label: the second label the author adds after opening, nil when
    # there is no other label to add
    Prepared = Struct.new(:title, :label, :extra_label, :body, :commit_count, keyword_init: true)

    # reviewers: who may be asked for a review, the authors who can submit
    # one in this repository; labels: every label a pull request may carry,
    # in id order — the second label is drawn from them
    def initialize(repo, authors, reviewers: authors, labels: [])
      @repo      = repo
      @authors   = authors
      @reviewers = reviewers
      @labels    = labels
    end

    # unpaired: the pairs that have a branch on one side only, { sources:, targets: }
    attr_reader :repo, :authors, :reviewers, :labels, :unpaired

    # Every numbered pair the repository holds, in numbering order: the
    # user who opens it (four pairs each, in the authors' order), the two
    # members asked to review it and the pull request that already joins the
    # pair, if any
    def plan
      sources, targets = self.class.pair_branches(repo.repository.branch_names)
      numbers = (sources.keys & targets.keys).sort
      @unpaired = { sources: sources.except(*numbers), targets: targets.except(*numbers) }
      assign_reviewers(numbers.map do |number|
        Pair.new(number:, source: sources[number], target: targets[number], user: author_for(number),
                 existing: repo.pull_requests.find_by(source_branch: sources[number], target_branch: targets[number]))
      end)
    end

    # Who opens pair number: four pairs per author, in the authors' order
    def author_for(number)
      authors[((number - 1) / PER_AUTHOR) % authors.size]
    end

    # Gives every pair without a pull request its reviewers (see
    # deal_reviewers) and returns the pairs; a pair that already has a pull
    # request keeps the reviewers it has and asks for none
    def assign_reviewers(pairs)
      pending = pairs.reject(&:existing)
      chosen  = pending.group_by(&:user).flat_map do |author, own|
        deal_reviewers(own).map { |pair, picked| [ pair.number, picked ] }
      end.to_h
      pairs.each { |pair| pair.reviewers = chosen.fetch(pair.number, []) }
      pairs
    end

    # What the pair's pull request gets when it is opened: the title, label
    # and opening summary from PULLS, then its newest commits; and the second
    # label its author adds afterwards
    def prepare(pair)
      commits, count = commits_of(pair)
      data           = pull_data(pair, commits)
      Prepared.new(title: data[:title], label: data[:label], extra_label: extra_label_for(pair, data[:label]),
                   body: self.class.body(data[:summary], commits, count), commit_count: count)
    end

    # The second label: any of the labels but the pull request's own, drawn
    # in a random order seeded by the source branch's name, so the dry run
    # names the one the run adds; nil when there is no other
    def extra_label_for(pair, own_label)
      labels.reject { |label| label.name == own_label }.sample(random: Random.new(Zlib.crc32(pair.source)))
    end

    # Opens the pull request with its title, body and own label, then — as
    # its author, the way the page's pickers do — asks the pair's reviewers
    # and adds the second label, so both land in its activity under the
    # author's name. A failed update leaves the pull request open, with the
    # service's message in its errors
    def open(pair, prepared)
      pull_request = create_service_class.new(repo, pair.user, create_params(pair, prepared)).call
      return pull_request unless pull_request.persisted?

      # A fresh record: the one just created carries skip_labels, set by the
      # service once its labels are written
      pull_request = repo.pull_requests.find(pull_request.id)
      updates      = []
      if pair.reviewers.any?
        updates << update(pair.user, pull_request, reviewer_ids: pair.reviewers.map(&:id).join(','))
      end
      if prepared.extra_label
        # label_ids is the whole set: one missing from it is removed
        updates << update(pair.user, pull_request, label_ids: (pull_request.labels.pluck(:id) + [ prepared.extra_label.id ]).uniq)
      end
      updates.reject(&:success?).each { |result| pull_request.errors.add(:base, result.message) }
      pull_request
    end

    # The opening summary, a Commits heading and the newest commits of the
    # pair, newest first; commits respond to short_id and title
    def self.body(summary, commits, count)
      listed = commits.first(LISTED_COMMITS).map { |commit| "- `#{commit.short_id}` #{commit.title}" }
      rest   = count - listed.size
      lines  = [ summary, '', '## Commits', '', *listed ]
      lines += [ '', "_#{rest} more #{rest == 1 ? 'commit' : 'commits'} — see the Commits tab._" ] if rest.positive?
      lines.join("\n")
    end

    # { number => branch name } for the source and the target branches; two
    # branches of a kind under one number are a mistake in the pushed names
    def self.pair_branches(names)
      sources, targets = {}, {}
      names.each do |name|
        match  = BRANCH.match(name) or next
        kind   = match[:kind] == 'source' ? sources : targets
        number = match[:number].to_i
        raise ArgumentError, "two #{match[:kind]} branches for pair #{match[:number]}: #{kind[number]} and #{name}" if kind.key?(number)

        kind[number] = name
      end
      [ sources, targets ]
    end

    private

    # [ pair, its reviewers ] for one author's pairs, in numbering order:
    # REVIEWERS_PER_PULL members who may review, never the author, the least
    # loaded first so each colleague gets the same number of the author's
    # pull requests, give or take one; ties are broken in a random order
    # seeded by the author, so a rerun, and the dry run before it, names the
    # same reviewers
    def deal_reviewers(own)
      pool   = reviewers - [ own.first.user ]
      counts = Hash.new(0)
      random = Random.new(Zlib.crc32(own.first.user.username.to_s))
      own.map do |pair|
        picked = pool.sort_by { |user| [ counts[user], random.rand ] }.first(REVIEWERS_PER_PULL)
        picked.each { |user| counts[user] += 1 }
        [ pair, picked ]
      end
    end

    # [ the newest LISTED_COMMITS commits, the pair's commit count ]
    def commits_of(pair)
      compare = Compare.new(repo.repository.compare_refs(pair.target, pair.source, straight: false), repo, straight: false)
      [ compare.commits(limit: LISTED_COMMITS), compare.commit_count ]
    end

    def pull_data(pair, commits)
      PULLS.fetch(pair.number) do
        { title: commits.first&.title || "Bring #{pair.target} up to date with #{pair.source}", label: nil,
          summary: "Brings `#{pair.target}` up to date with `#{pair.source}`." }
      end
    end

    def create_params(pair, prepared)
      {
        target_branch: pair.target, source_branch: pair.source,
        title: prepared.title, body: prepared.body,
        label_names: prepared.label ? [ prepared.label ] : []
      }
    end

    # An update by the pull request's author, what the page's reviewer and
    # label pickers send; the service reads reviewer ids as a comma-separated
    # string
    def update(user, pull_request, params)
      Repos::PullRequests::UpdateService.new(repo, user, params).call(pull_request)
    end

    # The demo keeps demo-dave a Member — he writes tickets and comments but
    # does not open pull requests — yet the list wants his four like everyone
    # else's, so that one check is waived here and nothing else; the pull
    # request is his like any other, and updating one's own needs no waiver.
    # Built on first use: this file loads without the application (test/unit).
    def create_service_class
      @create_service_class ||= Class.new(Repos::PullRequests::CreateService) do
        private

        def can?(object, action, subject)
          action == :write_pull_request || super
        end
      end
    end
  end
end
