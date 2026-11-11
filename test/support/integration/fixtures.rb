# frozen_string_literal: true

# Just-in-time fixture builders for the integration suites — see
# docs/integration_test_plan.md §3 / §4.
#
# The base set (demo team + demo-alice / demo-bob / demo-carol / demo-dave /
# demo-jenkins + per-user OAuth apps) is owned by db/seeds — the demo base
# (db/seeds/demo/00–02) plus the test extras in db/seeds/test.rb — loaded by
# integration:db on every bin/test run. When a plain `bin/rails test`
# process starts on a database without those seeds, `ensure_base!` rebuilds
# them through the same db/seeds code path; they persist (cases are
# non-transactional — the database is kept after a run for traceability and
# rebuilt from scratch only when the next run starts).
#
# Everything else a case needs is built on the spot through the real
# services, so fixtures behave exactly like production writes.

# DemoSeed (db/seeds/demo/00_context.rb) owns the base-set identities:
# usernames, team roles, team path. Side-effect-free module definition.
require Rails.root.join('db/seeds/demo/00_context.rb').to_s

module IntegrationTests
  module Fixtures
    # Single source of truth in the demo seed — never redefined here.
    BASE_ROLES = DemoSeed::ROLES
    TEAM_PATH  = DemoSeed::TEAM_PATH

    module_function

    # ---- base set ---------------------------------------------------------

    # The base set lives in db/seeds (demo base + test extras); nothing is
    # re-created here. Both the seeded and the on-demand paths run the same
    # code, so a database prepared either way holds the same rows.
    def ensure_base!
      return if base_seeded?

      Rails.application.load_seed
    end

    def base_seeded?
      Team.exists?(path: TEAM_PATH) && DemoSeed.users.size == DemoSeed::USERS.size
    end

    def demo_user(username)
      ensure_base!
      User.find_by!(username:)
    end

    def alice         = demo_user('demo-alice')
    def bob           = demo_user('demo-bob')
    def carol         = demo_user('demo-carol')
    def dave          = demo_user('demo-dave')
    def jenkins       = demo_user('demo-jenkins')
    def administrator = demo_user('demo-admin')

    def demo_team
      ensure_base!
      Team.find_by!(path: TEAM_PATH)
    end

    # A team none of the demo users belongs to (owned by the seeded admin):
    # existence must be hidden from alice. Created on demand per case.
    def foreign_team
      admin = User.find_by!(username: 'demo-admin')
      Team.create!(name: 'demo-foreign', path: "demo-foreign-#{SecureRandom.hex(4)}", owner_id: admin.id).tap do |team|
        Teams::BaseService.create_team_namespace!(team, admin)
        Teams::BaseService.create_team_owner!(admin, team)
      end
    end

    # A confirmed user of its own (username "<prefix>-<hex>"), built like the
    # demo users of db/seeds/demo/01_users.rb: for a class whose cases
    # compare totals of the token owner's /user lists, which every class
    # writing as alice would shift.
    def create_user(prefix)
      username = "#{prefix}-#{SecureRandom.hex(3)}"
      user = User.new(username:, name: username, email: "#{username}@example.com",
                      password: User::INITIAL_PASSWORD, need_change_password: false)
      user.skip_confirmation_notification!
      user.save!
      now = Time.current
      user.update_columns(confirmed_at: now)
      user.emails.update_all(state: Email.states[:active], confirmed_at: now)
      user
    end

    # A team of its own (path "<prefix>-<hex>", owned by administrator),
    # created through the production service — namespace, owner, state
    # template, then Team::ManageJob (inline in the suites): default labels,
    # ticket types, the sample KB space. For a class whose cases compare
    # totals over a whole team, which the other lanes would shift in the
    # demo team. members: { user => TeamRole ident }
    def create_team(prefix, members: {})
      path = "#{prefix}-#{SecureRandom.hex(3)}"
      team, = Teams::BaseService.create_team(administrator, { team: { name: path, path: } })
      members.each do |user, ident|
        team.team_members.create!(user_id: user.id, role_id: TeamRole.system(ident).id, active: true)
      end
      team.reload
    end

    # ---- repo builders ------------------------------------------------------

    # namespace: a Team, User or Namespace; files: { path => content } committed
    # on top of the initial README commit; readme: false yields an empty repo.
    # Path AND name are unique per namespace and cases are non-transactional
    # (the DB persists after a run for traceability), so taken values get an
    # incremental suffix instead of failing the uniqueness validations.
    def create_repo(namespace, path:, name: path, files: {}, readme: true, visibility: 'private', user: nil)
      user ||= alice
      namespace = namespace.is_a?(Namespace) ? namespace : namespace.namespace
      path, name = uniquified_repo_path_and_name(namespace, path, name)
      params = { repo: { name:, path:, namespace_path: namespace.complete_path, visibility: },
                 readme: readme ? 1 : 0 }
      repo = Repos::CreateService.new(user, params).create
      unless repo.persisted?
        raise "IntegrationTests::Fixtures.create_repo(#{path}) failed: #{repo.errors.full_messages.to_sentence}"
      end

      files = files.to_a
      if files.any?
        commit(repo.reload, branch: repo.default_branch,
                            files: files.map { |p, content| { method: 'add', path: p, content: } },
                            message: 'itest: fixture files', user:)
      end
      repo
    end

    # files: [{ method: 'add'|'update'|'remove', path:, content: }]
    # Creates the branch (from the repo's default branch) when it doesn't exist.
    def commit(repo, branch:, files:, message:, user: nil)
      user ||= alice
      options = { branch:, message: }
      options[:start_branch] = repo.default_branch unless repo.repository.branch_exists?(branch)
      result = Repos::Files::CommitService.new(user, repo, files, options).call
      unless result[:status] == :success
        raise "IntegrationTests::Fixtures.commit on #{repo.path_with_namespace}@#{branch} failed: #{result[:message]}"
      end
      result[:data][:commit]
    end

    def branch(repo, name:, from: nil)
      repo.repository.create_branch(name, from || repo.default_branch)
    end

    # Annotated tag; the release service then finds it already in place.
    # Repository#add_tag is positional: (tag_name, user, target, message).
    def tag(repo, name:, target: nil, message: 'itest fixture tag', user: nil)
      user ||= alice
      repo.repository.add_tag(name, user, target || repo.default_branch, message)
    end

    # Opens a pull request from a fresh branch (one commit the default branch
    # lacks) into the default branch.
    def pull_request(repo, title: 'itest fixture pull request', reviewers: [], user: nil)
      user ||= alice
      source = "itest-pr-#{SecureRandom.hex(4)}"
      commit(repo, branch: source,
                   files: [{ method: 'add', path: "itest/#{source}.md", content: "fixture commit #{source}\n" }],
                   message: "itest: #{source}", user:)
      params = { title:, source_branch: source, target_branch: repo.default_branch }
      params[:reviewer_ids] = reviewers.map(&:id).join(',') if reviewers.any?
      pr = Repos::PullRequests::CreateService.new(repo, user, params).call
      raise "IntegrationTests::Fixtures.pull_request failed: #{pr.errors.full_messages.to_sentence}" unless pr.persisted?

      pr
    end

    def release(repo, tag_version: "itest-tag-#{SecureRandom.hex(4)}", title: 'itest fixture release',
                description: 'itest fixture release notes', user: nil)
      user ||= alice
      tag(repo, name: tag_version, user:) unless repo.repository.find_tag(tag_version)
      result = Releases::CreateService.new(repo, user,
                                           { release: { tag_version:, title:, description:, ref: repo.default_branch } }).call
      raise "IntegrationTests::Fixtures.release failed: #{result.message}" unless result.success?

      result.payload[:release]
    end

    # ---- wiki / knowledge base ----------------------------------------------

    # Creates a wiki page (initialising the repo wiki on first use) and
    # returns the WikiNode.
    def wiki_page(repo, title:, content: 'itest fixture page', user: nil)
      user ||= alice
      wiki_space = repo.wiki_space || Repos::Wikis::InitService.new(repo, user).init_wiki.first
      raise 'IntegrationTests::Fixtures.wiki_page: wiki init failed' if wiki_space.nil?
      repo.association(:wiki_space).reset

      node, _page = Repos::Wikis::WikiService.new(nil, user, wiki_space, { title:, content: }).create
      node
    end

    # Team knowledge base: a document (git-backed WikiSpace) / a folder at the root
    def kb_doc(team = nil, name:, user: nil)
      team ||= demo_team
      user ||= alice
      space = KnowledgeBases::SpaceService.new(team, user, {}).create_space!(name:, parent_id: 0)
      space.wiki_entry
    end

    # The team's git-backed knowledge base (KnowledgeBase < Repo, Team#knowledge_base)
    # is created by the first document write. Folders created before it exists are
    # stamped repo_id 0 and stay invisible to the API scope forever — so every KB
    # fixture ensures the knowledge base first, keeping entry visibility independent
    # of case order.
    def ensure_team_knowledge_base!(team, user)
      return team.knowledge_base if team.knowledge_base

      kb_doc(team, name: "itest-kb-#{SecureRandom.hex(4)}", user:)
      team.reload.knowledge_base || raise('the first KB document did not create the team knowledge base')
    end

    def kb_folder(team = nil, name:, user: nil)
      team ||= demo_team
      user ||= alice
      ensure_team_knowledge_base!(team, user)
      KnowledgeBases::EntryService.new(team, user, {}).create_folder(name:, parent_id: 0)
    end

    # ---- ticket builders ------------------------------------------------------

    # The team's own copy of a system ticket type (e.g. 'issue', 'task').
    def ticket_type(team = nil, type_name)
      TicketType.for_team(team || demo_team).find_by!(type_name:)
    end

    # deadline defaults to 30 days out so it never counts as overdue (schedule
    # inheritance clamps an overdue parent's deadline; a fixed past date would
    # silently break that behaviour). type_name defaults to a seeded system
    # type (see db/seeds/002_ticket_data.rb: issue/bug/feature/question/chore).
    def ticket(team: nil, user: nil, title: 'itest fixture ticket', type_name: 'feature',
               description: 'created by the itest fixtures', deadline: 30.days.from_now.to_date, **extra)
      team ||= demo_team
      user ||= alice
      field_set = ticket_type(team, type_name)
      deadline_field = field_set.ticket_fields.find_by(field_key: 'cf_deadline')
      params = { ticket: { title:, description:, field_set_id: field_set.id, **extra } }
      if deadline_field
        params[:ticket_field_values] = [{ field_id: deadline_field.id, value: deadline.to_s }]
      end
      result = Tickets::CreateService.new(team, user, params).call
      raise "IntegrationTests::Fixtures.ticket failed: #{result.message}" unless result.success?

      result.payload[:ticket]
    end

    # ---- OAuth ----------------------------------------------------------------

    # A dynamically registered public client (RFC 7591 shape), like an agent
    def oauth_client(user: nil, scopes: 'user:read', redirect_uri: 'http://127.0.0.1:33419/callback')
      OauthApplication.create!(name: "itest agent #{SecureRandom.hex(4)}", description: '', site_url: '',
                               redirect_uri:, scopes:, confidential: false,
                               dynamically_registered: true, user:)
    end

    # ---- team roles -------------------------------------------------------------

    # Promotes / demotes a member of the demo team for one scenario. Cases
    # are non-transactional, so TestCase's teardown calls restore_base_roles!
    # to put the seeded roles back for the next case.
    def role!(user, ident, team: nil)
      team ||= demo_team
      team.team_members.find_by!(user_id: user.id).update!(role_id: TeamRole.system(ident).id)
    end

    # Re-asserts the seeded roles of the base members (idempotent)
    def restore_base_roles!
      team = Team.find_by(path: TEAM_PATH)
      return if team.nil?

      BASE_ROLES.each do |username, ident|
        member = team.team_members.joins(:user).find_by(users: { username: })
        next if member.nil?

        role_id = TeamRole.system(ident).id
        member.update_columns(role_id:) if member.role_id != role_id
      end
    end

    # ---- helpers ----------------------------------------------------------------

    # ('itest-users', 'itest-users') taken => ('itest-users-2', 'itest-users-2'), …
    def uniquified_repo_path_and_name(namespace, path, name)
      return [path, name] unless Repo.exists?(namespace_id: namespace.id, path:) || Repo.exists?(namespace_id: namespace.id, name:)

      (2..).each do |n|
        candidate = "#{path}-#{n}"
        candidate_name = name == path ? candidate : "#{name}-#{n}"
        return [candidate, candidate_name] unless Repo.exists?(namespace_id: namespace.id, path: candidate) ||
                                                  Repo.exists?(namespace_id: namespace.id, name: candidate_name)
      end
    end

    def namespace_path(source)
      case source
      when Namespace then source.complete_path
      when Team, User then source.namespace.complete_path
      else raise ArgumentError, "not a namespace source: #{source.inspect}"
      end
    end
  end
end
