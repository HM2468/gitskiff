# frozen_string_literal: true

# Shared base of the three integration suites (api / mcp / mail) — see
# docs/testing/integration_test_plan.md §4.
#
# Cases are ActionDispatch::IntegrationTests: full routing and middleware,
# no server, no HTTP client. The request surface is deliberately shaped like
# the old ApiE2E::TestCase so converted files stay mechanical:
#
#   api_get('/x', scope: 1)          # query kwargs, default token
#   api_post('/x', body)             # positional JSON body kept
#   api_patch / api_put / api_delete
#   api_get(path, token: 'x')        # explicit token (nil = anonymous)
#   api_post(path, form: {...})      # multipart upload
#
# Assertions keep their old names: assert_status / assert_error /
# assert_paginated / assert_matches_spec.
module IntegrationTests
  class TestCase < ActionDispatch::IntegrationTest
    include Devise::Test::IntegrationHelpers
    # git_clone / git_commit / git_push against the integration http-gate
    include IntegrationTests::GitClient

    # Non-transactional ON PURPOSE: after a run gitskiff_test keeps every row
    # the cases wrote, so results can be traced and confirmed in the database
    # (bin/rails runner / psql). The run-level reset — integration:db
    # rebuilds the database from scratch when the next run starts — is the
    # only cleanup: within a run, cases share class-level fixtures and later
    # cases work on top of the data earlier ones left (shared_fixture below).
    # Fixture builders uniquify names where uniqueness is enforced
    # (IntegrationTests::Fixtures.create_repo appends a suffix when the path
    # is taken).
    self.use_transactional_tests = false

    Response = Struct.new(:status, :headers, :body, :json, keyword_init: true) do
      def header(name) = headers[name.to_s.downcase]
    end

    # The default PAT carries every scope, so no case is skipped for a
    # missing scope; negative-scope cases mint their own narrow token.
    ALL_SCOPES = PersonalAccessToken::RESOURCES.product(%w[write]).map { |r, level| "#{r}:#{level}" }.freeze

    setup :require_integration_gitaly
    setup :start_git_stack
    setup :run_sidekiq_inline
    teardown :restore_sidekiq_mode
    teardown :clear_mail_deliveries
    teardown :restore_base_roles
    teardown :revoke_minted_tokens

    # ---- run-loop plumbing --------------------------------------------------

    # The integration gitaly started by Procfile.test (GITALY_INTEGRATION_PORT,
    # same default as the test-env storages entry in config/settings.yml).
    GITALY_PORT = ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i

    # Cases write git data through the integration gitaly. A bare
    # `bin/rails test` without the stack skips them with a pointer instead
    # of failing on connection-refused.
    def require_integration_gitaly
      TCPSocket.new('127.0.0.1', GITALY_PORT).close
    rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
      skip 'integration gitaly is not running — start the test stack with bin/test'
    end

    # EventBus fanout and mail delivery run synchronously inside the request.
    # Sidekiq 8 has no mode reader, only predicates — map back to the setter.
    def run_sidekiq_inline
      # Ref callbacks must return before we drain post-processing: what they
      # hand to Git::PostReceiveJob is recorded in place of a queue (the
      # receipts are read back from the database by GitClient#git_push and
      # run by hand). Other feature jobs retain the suite's synchronous
      # behavior.
      capture_enqueues(Git::PostReceiveJob)
      @integration_sidekiq_mode = if Sidekiq::Testing.inline? then :inline
                                    elsif Sidekiq::Testing.fake? then :fake
                                    else :disable
                                    end
      Sidekiq::Testing.inline!
    end

    def restore_sidekiq_mode
      restore_singleton_method(Git::PostReceiveJob, :perform_later)
      return unless @integration_sidekiq_mode

      Sidekiq::Testing.public_send({ inline: :inline!, fake: :fake!, disable: :disable! }.fetch(@integration_sidekiq_mode, :disable!))
    end

    def clear_mail_deliveries
      ActionMailer::Base.deliveries.clear
    end

    # Non-transactional cases: a case may promote/demote the seeded members
    # (IntegrationTests::Fixtures.role!); put the seeded roles back so the
    # next case starts from the base set.
    def restore_base_roles
      IntegrationTests::Fixtures.restore_base_roles!
    end

    # ---- fixtures ---------------------------------------------------------

    # Declares a fixture built once per test class and shared by all of its
    # cases (see docs/testing/integration_test_plan.md §1 principle 4):
    #
    #   shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pulls') }
    #
    # The block runs in the first case that calls the reader (so helpers and
    # assertions work in it); later cases get the cached value. A failing
    # block caches nothing, so the next case retries. Cases never clean up
    # repo data: what one case writes stays for the cases after it (and for
    # tracing the run in gitskiff_test). Write cases therefore use unique
    # names and assert on what they wrote themselves, never on totals a
    # write could shift; a class whose read cases compare totals keeps its
    # writes in a separate sandbox fixture, and compares totals only over a
    # team / user of its own (Fixtures.create_team / create_user), never
    # over the demo team or alice, which the other lanes write to.
    def self.shared_fixture(name, &builder)
      define_method(name) do
        cache = self.class.shared_fixtures
        cache.key?(name) ? cache[name] : (cache[name] = instance_exec(&builder))
      end
    end

    def self.shared_fixtures
      @shared_fixtures ||= {}
    end

    def alice         = IntegrationTests::Fixtures.alice
    def bob           = IntegrationTests::Fixtures.bob
    def eve           = IntegrationTests::Fixtures.eve
    def carol         = IntegrationTests::Fixtures.carol
    def dave          = IntegrationTests::Fixtures.dave
    def jenkins       = IntegrationTests::Fixtures.jenkins
    def administrator = IntegrationTests::Fixtures.administrator
    def demo_team     = IntegrationTests::Fixtures.demo_team
    def foreign_team  = @foreign_team ||= IntegrationTests::Fixtures.foreign_team

    # Base-set identities come from DemoSeed (db/seeds/demo/00_context.rb);
    # the helpers keep their short names for the converted cases.
    def user_path = @user_path ||= alice.username
    def team_path = DemoSeed::TEAM_PATH

    # "ns/repo" => /namespaces/ns/repos/repo
    def repo_url(full_path)
      namespace_path, repo_path = full_path.split('/', 2)
      "/namespaces/#{namespace_path}/repos/#{repo_path}"
    end

    # ---- token ------------------------------------------------------------
    def token
      @token ||= token_for(alice)
    end

    # A PAT for any user; all scopes unless narrowed (negative-scope cases).
    # Minted per case and revoked by teardown: cases are non-transactional,
    # so tokens kept around would pile up against the 50-active-tokens
    # validation before the run ends.
    def token_for(user, *scopes)
      pat = user.personal_access_tokens.create!(
        name: "itest-#{SecureRandom.hex(4)}", scopes: scopes.presence || ALL_SCOPES, expiry: 'never'
      )
      (@minted_token_ids ||= []) << pat.id
      pat.raw_token
    end

    # delete_all, not destroy: PAT destroy callbacks publish security events.
    def revoke_minted_tokens
      PersonalAccessToken.where(id: @minted_token_ids).delete_all if @minted_token_ids
      @minted_token_ids = nil
    end

    # ---- request surface ----------------------------------------------------

    def api_get(path, token: self.token, accept: 'application/json', **params)
      headers = { 'Accept' => accept }
      headers['Authorization'] = "Bearer #{token}" if token
      # headers: must not be the trailing argument: a shorthand keyword before
      # the line break would swallow the next line as its value.
      get "/api/v2#{path}", headers:, params: params.presence
      wrap_response
    end

    def api_post(path, body = nil, token: self.token, form: nil)
      api_write(:post, path, body, token:, form:)
    end

    def api_patch(path, body = nil, token: self.token, form: nil)
      api_write(:patch, path, body, token:, form:)
    end

    def api_put(path, body = nil, token: self.token, form: nil)
      api_write(:put, path, body, token:, form:)
    end

    def api_delete(path, body = nil, token: self.token, form: nil)
      api_write(:delete, path, body, token:, form:)
    end

    def api_write(verb, path, body, token:, form:)
      headers = { 'Accept' => 'application/json' }
      headers['Authorization'] = "Bearer #{token}" if token
      if form
        public_send(verb, "/api/v2#{path}", params: form, headers:)
      elsif body
        public_send(verb, "/api/v2#{path}", params: body, headers:, as: :json)
      else
        public_send(verb, "/api/v2#{path}", headers:)
      end
      wrap_response
    end
    private :api_write

    # Multipart upload field for api_post(path, form: { file: upload_file(...) })
    def upload_file(content, filename:, content_type:)
      Rack::Test::UploadedFile.new(StringIO.new(content), content_type, original_filename: filename)
    end

    # ---- responses -----------------------------------------------------------

    def wrap_response
      content_type = response.headers['Content-Type'].to_s
      json = nil
      if content_type.include?('json') && response.body.present?
        json = begin
          JSON.parse(response.body)
        rescue JSON::ParserError
          nil
        end
      end
      downcased = response.headers.each_with_object({}) { |(key, value), all| all[key.to_s.downcase] = value }
      Response.new(status: response.status, headers: downcased, body: response.body, json:)
    end
    private :wrap_response

    # GET /user of the token owner, cached per case
    def me
      @me ||= api_get('/user').tap { |r| assert_status 200, r }.json
    end

    # ---- assertions ------------------------------------------------------------

    def assert_status(expected, resp)
      assert_equal expected, resp.status, -> { "Expected HTTP #{expected}, got #{resp.status}: #{resp.body.to_s[0, 500]}" }
    end

    # Standard error shape: {"error":{"code","message","details"}}
    def assert_error(resp, status, code)
      assert_status status, resp
      assert_kind_of Hash, resp.json, 'error body must be JSON'
      assert_equal code, resp.json.dig('error', 'code'), resp.body
      assert resp.json.dig('error', 'message').is_a?(String), 'error.message must be a string'
    end

    def assert_paginated(resp)
      assert_kind_of Array, resp.json
      assert_match(/\A\d+\z/, resp.header('x-total-count').to_s, 'X-Total-Count header missing')
      assert_match(/\A\d+\z/, resp.header('x-total-pages').to_s, 'X-Total-Pages header missing')
    end

    # Validates the body against the documented schema of
    # (verb, path template, resp.status), e.g. assert_matches_spec(r, :get, '/namespaces/{namespace_path}')
    def assert_matches_spec(resp, verb, path_template)
      pointer = IntegrationTests::OpenAPI.response_schema_pointer(verb, path_template, resp.status)
      return assert_nil resp.json, 'undocumented JSON body' if pointer.nil? && resp.json.nil?

      flunk "#{verb.upcase} #{path_template} #{resp.status}: no JSON schema documented" unless pointer
      errors = IntegrationTests::OpenAPI.schemer.ref(pointer).validate(resp.json).first(5)
      assert errors.empty?, lambda {
        "#{verb.upcase} #{path_template} #{resp.status} does not match #{pointer}:\n" +
          errors.map { |e| "  - #{e['error']} (at #{e['data_pointer'].to_s.empty? ? '/' : e['data_pointer']})" }.join("\n")
      }
    end

    # Skips the case when the token lacks the scope the endpoint requires
    # (negative-scope cases mint a narrow token on purpose)
    def skip_if_insufficient_scope(resp)
      return unless resp.json.is_a?(Hash) && resp.json.dig('error', 'code') == 'insufficient_scope'

      skip "token lacks the #{resp.json.dig('error', 'details', 'required_scope')} scope"
    end
  end
end
