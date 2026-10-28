# frozen_string_literal: true

# Development data for the optional Jenkins stack of bin/dev --ci
# (bin/dev-jenkins, docs/jenkins_ci.md "Seeding"). Idempotent: every run
# looks the records up first and only creates or repairs what is missing, so
# it can run on every bin/dev --ci start. Never touches other accounts.
#
#   ci:seed               before Jenkins starts: the bot user's (seeded by
#                         db/seeds/005_ci_bot_user.rb) team membership,
#                         avatar and personal access token, the team's
#                         Jenkins integration and repository binding; writes
#                         the checkout credential and repository URL for
#                         Jenkins (JCasC) to CI_SEED_DIR
#   ci:seed:jenkins_token once Jenkins is up: generates an API token of its
#                         admin user and stores it in the integration
#
# CI_SEED_REPO      team repo to bind, "<team>/<repo>" (default demo-team/gitskiff)
# CI_SEED_DIR       where Jenkins' files go (default tmp/jenkins_seed)
# JENKINS_URL       Jenkins as Rails reaches it (default http://localhost:8080)
# JENKINS_ADMIN_PASSWORD  the Jenkins admin password (default gitskiff-dev-jenkins)
require 'net/http'

module CiSeed
  BOT_USERNAME = 'jenkins-ci'
  INTEGRATION_NAME = 'Local Jenkins (bin/dev --ci)'
  JOB_NAME = 'gitskiff' # the job docker/jenkins/casc.yaml seeds
  TOKEN_NAME = 'jenkins-ci checkout (bin/dev --ci)'

  module_function

  # Blank variables (an empty KEY= in .env) mean the default
  def env(key, default) = ENV[key].presence || default

  def seed_dir = Pathname(env('CI_SEED_DIR', Rails.root.join('tmp/jenkins_seed').to_s))
  def jenkins_url = env('JENKINS_URL', 'http://localhost:8080')
  def jenkins_password = ENV['JENKINS_ADMIN_PASSWORD'].presence || 'gitskiff-dev-jenkins'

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

  # Named after the account, like every demo avatar (db/seeds/demo/05_avatars.rb)
  AVATAR = Rails.root.join("db/seeds/demo/avatars/#{BOT_USERNAME}.jpeg")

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

  # Read access to the team's repos: the contractor role (Reader). An existing
  # membership keeps its role; a locked one is unlocked, since the bot needs it.
  def join_team(user, team)
    member = team.team_members.find_by(user_id: user.id)
    if member.nil?
      team.team_members.create!(user:, role_id: TeamRole.system(TeamRole::CONTRACTOR).id, active: true)
      log "added #{BOT_USERNAME} to #{team.path} as contractor"
    elsif !member.active?
      member.update!(active: true)
      log "unlocked #{BOT_USERNAME} in #{team.path}"
    end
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

  # Found by the seed's own bot user, so renaming it in Team Settings does not
  # create a second one. Enabled state and other settings edited there are
  # kept; only the endpoint and account the stack needs are kept in step.
  def integration(team, bot)
    record = Cicd::Integration.find_by(provider: 'jenkins', scope_type: 'team', scope_id: team.id, bot_user_id: bot.id)
    record ||= Cicd::Integration.new(provider: 'jenkins', scope_type: 'team', scope_id: team.id, bot_user: bot,
                                     name: INTEGRATION_NAME, enabled: true)
    created = record.new_record?
    record.assign_attributes(base_url: jenkins_url, settings: (record.settings || {}).merge('username' => 'admin'))
    return record unless record.changed?

    record.save!
    log "#{created ? 'created' : 'updated'} the Jenkins integration of #{team.path}"
    record
  end

  # The job is one Jenkins project, so one binding per integration: switching
  # CI_SEED_REPO moves it to the new repository
  def binding(integration, repo)
    current = integration.integration_repos.find_by(external_project_id: JOB_NAME)
    return if current&.repo_id == repo.id

    if current
      current.destroy!
      log "unbound #{current.repo.path_with_namespace} from the job #{JOB_NAME}"
    end
    integration.integration_repos.create!(repo:, binding_key: JOB_NAME, external_project_id: JOB_NAME, enabled: true)
    log "bound #{repo.path_with_namespace} to the job #{JOB_NAME}"
  end

  def seed!
    team, repo = repo!
    bot = bot_user
    avatar(bot)
    join_team(bot, team)
    token = checkout_token(bot)
    record = integration(team, bot)
    binding(record, repo)

    # Jenkins clones over plain HTTP: its containers do not trust bin/dev's
    # optional mkcert CA, and port 80 always serves HTTP
    files = { 'git_username' => bot.username, 'git_token' => token,
              'repo_url' => "http://#{Settings.gitskiff.host}/#{repo.path_with_namespace}.git",
              'integration_id' => record.id }
    changed = files.map { |name, value| write(name, value) }.any?
    log(changed ? "wrote the Jenkins checkout settings to #{seed_dir}" : 'nothing to change')
  end

  # --- Jenkins API token ------------------------------------------------------

  def jenkins_request(request, auth)
    uri = URI(jenkins_url)
    request.basic_auth('admin', auth)
    Net::HTTP.start(uri.host, uri.port, open_timeout: 5, read_timeout: 15) { |http| http.request(request) }
  end

  def token_valid?(token)
    jenkins_request(Net::HTTP::Get.new('/whoAmI/api/json'), token).is_a?(Net::HTTPSuccess)
  end

  # Password sign-in needs a crumb from the same session
  def generate_jenkins_token
    crumb_response = jenkins_request(Net::HTTP::Get.new('/crumbIssuer/api/json'), jenkins_password)
    abort "[ci:seed] Jenkins rejected admin / JENKINS_ADMIN_PASSWORD (HTTP #{crumb_response.code})" unless crumb_response.is_a?(Net::HTTPSuccess)
    crumb = JSON.parse(crumb_response.body)
    request = Net::HTTP::Post.new('/me/descriptorByName/jenkins.security.ApiTokenProperty/generateNewToken')
    request[crumb.fetch('crumbRequestField')] = crumb.fetch('crumb')
    request['Cookie'] = crumb_response.get_fields('set-cookie').to_a.map { |c| c.split(';').first }.join('; ')
    request.set_form_data('newTokenName' => 'gitskiff')
    response = jenkins_request(request, jenkins_password)
    abort "[ci:seed] Jenkins did not issue an API token (HTTP #{response.code})" unless response.is_a?(Net::HTTPSuccess)
    JSON.parse(response.body).dig('data', 'tokenValue')
  end

  # Reuses the stored token while Jenkins still accepts it; writes the
  # integration only when its token differs
  def store_jenkins_token!
    record = Cicd::Integration.find_by(id: read('integration_id')) or abort '[ci:seed] run ci:seed first'
    token = read('jenkins_api_token')
    unless token && token_valid?(token)
      token = generate_jenkins_token
      write('jenkins_api_token', token)
      log 'generated a Jenkins API token for admin'
    end
    return log('the integration already holds the Jenkins API token') if record.api_token_secret == token

    record.update!(api_token_secret: token)
    log "stored the Jenkins API token in the integration of #{Team.find(record.scope_id).path}"
  end
end

namespace :ci do
  desc 'Seed the bot user, Jenkins integration and checkout credentials for bin/dev --ci'
  task seed: :environment do
    CiSeed.seed!
  end

  namespace :seed do
    desc 'Generate a Jenkins API token and store it in the seeded integration'
    task jenkins_token: :environment do
      CiSeed.store_jenkins_token!
    end
  end
end
