# frozen_string_literal: true

# Development data for the optional Jenkins stack of bin/dev --ci
# (bin/dev-jenkins, docs/operations/jenkins_ci.md "Seeding"). Idempotent: every run
# looks the records up first and only creates or repairs what is missing, so
# it can run on every bin/dev --ci start. Never touches other accounts.
#
#   ci:seed   before Jenkins starts: the bot user's (seeded by
#             db/seeds/005_ci_bot_user.rb) team membership, avatar and
#             personal access token, the team's Jenkins integration with its
#             trigger signing secret, the repository's CI/CD job, the Jenkins
#             host in the cicd.allowed_hosts system setting and, once, a
#             branch protection policy requiring the checks and code owner
#             review on the default branch; writes the checkout credential,
#             repository URL and signing secret for Jenkins (JCasC) to
#             CI_SEED_DIR
#
# CI_SEED_REPO      team repo to bind, "<team>/<repo>" (default demo-team/gitskiff)
# CI_SEED_PIPELINES more repositories of that team, each with its own checks,
#                   space separated: "<team>/<repo>:<check>,<check> ...". Each
#                   gets the job "ci" and a Jenkins pipeline named after it
# CI_SEED_DIR       where Jenkins' files go (default tmp/jenkins_seed)
# JENKINS_URL       Jenkins as Rails reaches it (default http://jenkins.gitskiff.test,
#                   the dev nginx in front of the stack's port 8080)

module CiSeed
  BOT_USERNAME = 'jenkins-ci'
  INTEGRATION_NAME = 'Local Jenkins (bin/dev --ci)'
  TOKEN_NAME = 'jenkins-ci checkout (bin/dev --ci)'
  # The repository's CI/CD job: its checks are the stages of the root
  # Jenkinsfile, triggered through the Generic Webhook Trigger of the
  # pipeline docker/jenkins/casc.yaml seeds
  JOB_KEY = 'ci'
  TRIGGER_PATH = '/generic-webhook-trigger/invoke?token=gitskiff-ci'
  CHECKS = [
    { 'key' => 'lint', 'name' => 'Lint' }, { 'key' => 'i18n', 'name' => 'I18n' },
    { 'key' => 'api-docs', 'name' => 'API docs' }, { 'key' => 'go-test', 'name' => 'Go tests' },
    { 'key' => 'test', 'name' => 'Rails tests' }
  ].freeze
  # The checks the seeded policy requires; go-test and api-docs only report
  REQUIRED_CHECKS = %w[lint i18n test].freeze
  POLICY_NAME = 'CI checks (bin/dev --ci)'

  module_function

  # Blank variables (an empty KEY= in .env) mean the default
  def env(key, default) = ENV[key].presence || default

  def seed_dir = Pathname(env('CI_SEED_DIR', Rails.root.join('tmp/jenkins_seed').to_s))
  def jenkins_url = env('JENKINS_URL', 'http://jenkins.gitskiff.test')

  def log(message) = puts("[ci:seed] #{message}")

  # Rewrites only on change, so repeated runs leave the files untouched.
  # Returns whether the file changed.
  def write(name, value)
    seed_dir.mkpath
    path = seed_dir.join(name)
    changed = !(path.file? && path.read == value.to_s)
    File.write(path, value.to_s) if changed
    File.chmod(0o600, path)
    changed
  end

  def read(name)
    path = seed_dir.join(name)
    path.file? ? path.read.strip.presence : nil
  end

  def repo!
    team_path, repo_path = env('CI_SEED_REPO', 'demo-team/gitskiff').split('/', 2)
    team = Team.find_by(path: team_path) or abort "[ci:seed] team #{team_path} not found (CI_SEED_REPO)"
    repo = team.repos.find_by(path: repo_path) or abort "[ci:seed] repo #{team_path}/#{repo_path} not found (CI_SEED_REPO)"
    [ team, repo ]
  end

  # Created by db/seeds/005_ci_bot_user.rb on new databases; loaded here for
  # databases seeded before that file existed
  def bot_user
    user = User.find_by(username: BOT_USERNAME)
    return user if user

    load Rails.root.join('db/seeds/005_ci_bot_user.rb')
    User.find_by(username: BOT_USERNAME) or abort "[ci:seed] could not create #{BOT_USERNAME}"
  end

  # The Jenkins butler artwork (db/seeds/demo/avatars/README.md for the
  # license), shared with the demo-jenkins demo user: the bot has no picture
  # of its own.
  AVATAR = Rails.root.join('db/seeds/demo/avatars/demo-jenkins.jpeg')

  # The demo seed sets it on new databases; an avatar a user set is kept.
  # Needs MinIO; a failure only costs the picture.
  def avatar(user)
    return if user.avatar.present?

    File.open(AVATAR, 'rb') do |io|
      file = ActionDispatch::Http::UploadedFile.new(tempfile: io, filename: AVATAR.basename.to_s, type: 'image/jpeg')
      user.upload_avatar(file) ? log("set the avatar of #{BOT_USERNAME}") : log('could not upload the avatar (MinIO?)')
    end
  rescue StandardError => e
    log "could not upload the avatar: #{e.class}: #{e.message}"
  end

  # Read access to the team's repos: the member role (Viewer) — contractors
  # have no repository access. A membership an older ci:seed created as
  # contractor is moved to member; any other role is kept, since someone chose
  # it in the UI. A locked one is unlocked, since the bot needs it.
  def join_team(user, team)
    member = team.team_members.find_by(user_id: user.id)
    if member.nil?
      team.team_members.create!(user:, role_id: TeamRole.system(TeamRole::MEMBER).id, active: true)
      log "added #{BOT_USERNAME} to #{team.path} as member"
      return
    end

    unless member.active?
      member.update!(active: true)
      log "unlocked #{BOT_USERNAME} in #{team.path}"
    end
    return unless member.team_role&.ident == TeamRole::CONTRACTOR

    member.update!(role_id: TeamRole.system(TeamRole::MEMBER).id)
    log "moved #{BOT_USERNAME} from contractor to member (contractors have no repository access)"
  end

  # The token is shown once, so it is kept in the seed dir and reused while
  # it still authenticates
  # A token that no longer works (revoked, the seed dir deleted) is replaced.
  # The seed's previous token is deleted: token names are unique per user,
  # and only this seed uses the name on its own bot account.
  def checkout_token(user)
    stored = read('git_token')
    current = stored && PersonalAccessToken.authenticate(stored)
    return stored if current&.user_id == user.id

    user.personal_access_tokens.where(name: TOKEN_NAME).destroy_all
    token = user.personal_access_tokens.create!(name: TOKEN_NAME, scopes: [ 'repo:read' ], expiry: 'never')
    log 'created a repo:read personal access token'
    token.raw_token
  end

  # Shared with Jenkins, whose Generic Webhook Trigger verifies the trigger
  # signature with it; kept in the seed dir so reruns reuse it
  def signing_secret
    read('signing_secret') || SecureRandom.hex(32).tap { |secret| write('signing_secret', secret) }
  end

  # Found by the seed's own bot user, so renaming it in Team Settings does not
  # create a second one. Enabled state and other settings edited there are
  # kept; only the endpoint and signing secret the stack needs are kept in step.
  def integration(team, bot)
    record = Cicd::Integration.find_by(provider: 'jenkins', scope_type: 'team', scope_id: team.id, bot_user_id: bot.id)
    record ||= Cicd::Integration.new(provider: 'jenkins', scope_type: 'team', scope_id: team.id, bot_user: bot,
                                     name: INTEGRATION_NAME, enabled: true)
    created = record.new_record?
    secret = signing_secret
    record.base_url = jenkins_url
    record.signing_secret = secret unless !created && record.secret_value(:config, :signing_secret) == secret
    return record unless record.changed?

    record.save!
    log "#{created ? 'created' : 'updated'} the Jenkins integration of #{team.path}"
    record
  end

  # [repo, check keys] of CI_SEED_PIPELINES. Their Jenkins pipelines are named
  # after the repository, so the name of the CI_SEED_REPO one is taken.
  def extra_pipelines(team)
    env('CI_SEED_PIPELINES', '').split.map do |spec|
      full_path, checks = spec.split(':', 2)
      team_path, repo_path = full_path.split('/', 2)
      keys = checks.to_s.split(',')
      abort "[ci:seed] #{spec}: expected <team>/<repo>:<check>,<check> (CI_SEED_PIPELINES)" if keys.empty?
      abort "[ci:seed] #{full_path}: not a repository of #{team.path} (CI_SEED_PIPELINES)" unless team_path == team.path

      repo = team.repos.find_by(path: repo_path) or abort "[ci:seed] repo #{full_path} not found (CI_SEED_PIPELINES)"
      abort "[ci:seed] #{full_path}: the pipeline name gitskiff is taken" if repo.path == 'gitskiff'
      [ repo, keys ]
    end
  end

  # The stored value needs no Gitaly, which bin/dev --ci is still starting
  def default_branch(repo) = repo.stored_default_branch.presence || repo.default_branch

  # One job per seeded repository: jobs of the integration for other
  # repositories (or from an older seed) are removed, or disabled when they
  # have check history.
  def remove_stale_jobs(integration, repos)
    integration.integration_repos.where.not(repo_id: repos.map(&:id))
               .or(integration.integration_repos.where.not(binding_key: JOB_KEY))
               .find_each do |stale|
      if stale.check_runs.exists?
        stale.update_columns(enabled: false, updated_at: Time.current) if stale.enabled?
      else
        stale.destroy!
      end
      log "removed the job #{stale.binding_key} of #{stale.repo.path_with_namespace}"
    end
  end

  def job(integration, repo, trigger_path:, config:)
    current = integration.integration_repos.find_or_initialize_by(repo:, binding_key: JOB_KEY)
    current.assign_attributes(trigger_path:, enabled: true, config: (current.config || {}).merge(config))
    return unless current.changed?

    created = current.new_record?
    current.save!
    log "#{created ? 'created' : 'updated'} the job #{JOB_KEY} of #{repo.path_with_namespace}"
  end

  # Jenkins is on a loopback / private address in development; outbound
  # triggers only reach such hosts when an admin lists them
  def allow_jenkins_host
    host = URI(jenkins_url).host
    setting = SystemSetting.find_or_initialize_by(key: 'cicd')
    current = setting.value.to_h['allowed_hosts'].to_s
    return if Cicd::AllowedHosts.new(current).allowed?(host)

    setting.value = setting.value.to_h.merge('allowed_hosts' => [ current.presence, host ].compact.join(', '))
    setting.save!
    log "allowed #{host} in the CI/CD system settings"
  end

  # Created once; later edits in Repository settings → Branch protection are
  # kept. Merging into the default branch then needs the checks to pass and
  # Jenkinsfile changes a code owner's approval (CODEOWNERS)
  def branch_protection(repo)
    return if repo.branch_protection_policies.exists?(name: POLICY_NAME)

    policy = repo.branch_protection_policies.build(
      name: POLICY_NAME, state: 'active', push_permission: 'developers', merge_permission: 'developers',
      required_approval_count: 0, require_status_checks: true, require_code_owner_review: true,
      status_check_rules: { 'version' => 2, 'required_checks' => REQUIRED_CHECKS.map { |key| "#{JOB_KEY}/#{key}" } }
    )
    branch = default_branch(repo)
    policy.targets.build(target_type: 'exact', pattern: branch)
    policy.save!
    log "protected #{branch} of #{repo.path_with_namespace}: checks #{REQUIRED_CHECKS.join(', ')} and code owner review"
  end

  def clone_url(repo) = "http://#{Settings.gitskiff.host}/#{repo.path_with_namespace}.git"

  def seed!
    team, repo = repo!
    bot = bot_user
    avatar(bot)
    join_team(bot, team)
    token = checkout_token(bot)
    record = integration(team, bot)
    extras = extra_pipelines(team).reject { |extra, _| extra.id == repo.id }
    remove_stale_jobs(record, [ repo, *extras.map(&:first) ])
    job(record, repo, trigger_path: TRIGGER_PATH, config: { 'checks' => CHECKS, 'events' => [ 'pull_request' ] })
    extras.each do |extra, keys|
      # Pushes too, on the default branch only: older branches have no Jenkinsfile
      job(record, extra, trigger_path: "/generic-webhook-trigger/invoke?token=#{extra.path}-ci",
                         config: { 'checks' => keys.map { |key| { 'key' => key } },
                                   'events' => %w[pull_request push], 'branch_filters' => [ default_branch(extra) ] })
    end
    allow_jenkins_host
    branch_protection(repo)

    # Jenkins clones over plain HTTP: its containers do not trust bin/dev's
    # optional mkcert CA, and port 80 always serves HTTP
    files = { 'git_username' => bot.username, 'git_token' => token, 'repo_url' => clone_url(repo),
              # One "<name> <url> <default branch>" line per extra pipeline
              'pipelines' => extras.map { |extra, _| "#{extra.path} #{clone_url(extra)} #{default_branch(extra)}\n" }.join }
    changed = files.map { |name, value| write(name, value) }.any?
    log(changed ? "wrote the Jenkins checkout settings to #{seed_dir}" : 'nothing to change')
  end
end

namespace :ci do
  desc 'Seed the bot user, Jenkins integration, CI/CD job and checkout credentials for bin/dev --ci'
  task seed: :environment do
    CiSeed.seed!
  end
end
