# frozen_string_literal: true

require 'open3'
require 'socket'
require 'tmpdir'

# A real git client against the integration http-gate — see
# docs/integration_test_plan.md §4. Included into IntegrationTests::TestCase.
#
# Cases clone and push over smart HTTP with a PAT embedded in the URL
# (http://<username>:<pat>@127.0.0.1:<gate>/<namespace>/<repo>.git), the way
# users do. The whole production path answers: http-gate → the in-process
# Rails app (IntegrationTests::RailsServer: PAT scopes, repo permissions,
# team rules) → gitaly → pre-receive checks (forwarded by the internal-API
# stub: branch protection, push rules) → post-receive. The post-receive hook
# enqueues the push events onto a dedicated Redis database (see
# bin/render-integration-hooks); git_push drains that queue right after the
# push and executes every Git::PostReceiveJob in-process, so push events,
# PR refreshes and the notifications behind them are done when it returns.
#
#   work = git_clone(repo, user: bob)                 # PAT minted for bob (repo:write)
#   git_commit(work, message: 'x', files: { 'a.md' => "a\n" }, branch: 'topic')
#   git_push(work)                                    # pushes the current branch
#   git_push(work, 'HEAD:main', expect: :failure)     # asserts the rejection
#   git_clone_result(repo, user: nil)                 # anonymous, Result only
#
# A push is also the quickest way to prepare git data: one push carries any
# number of commits, branches and tags.
module IntegrationTests
  module GitClient
    GATE_PORT = ENV.fetch('INTEGRATION_GATE_PORT', '9996').to_i
    PUSH_QUEUE = 'queue:post_receive'
    PUSH_REDIS_DB = ENV.fetch('INTEGRATION_PUSH_REDIS_DB', '15').to_i

    # No global / system config (credential helpers, signing, hooks of the
    # developer's machine), never prompt for credentials.
    GIT_ENV = {
      'GIT_CONFIG_GLOBAL' => File::NULL,
      'GIT_CONFIG_NOSYSTEM' => '1',
      'GIT_TERMINAL_PROMPT' => '0',
      'GIT_ASKPASS' => nil,
      'SSH_ASKPASS' => nil
    }.freeze
    GIT_CONFIG = %w[-c credential.helper= -c init.defaultBranch=main -c advice.detachedHead=false].freeze

    Result = Struct.new(:success, :output, keyword_init: true) do
      def success? = success
    end

    # A working copy: dir, the repo it was cloned from and the user it acts as
    WorkingCopy = Struct.new(:dir, :repo, :user, keyword_init: true)

    def self.included(base)
      base.teardown :remove_working_copies
    end

    # The lane of test/integration_plan.rb that owns the git client: the
    # RailsServer port and the push queue exist once per run
    GIT_LANE = 'git'

    class << self
      # Rails server up, gate reachable, no stale push events — once per process
      def ensure_stack!
        return if @stack_ready

        lane = ENV['INTEGRATION_LANE']
        if lane.present? && lane != GIT_LANE
          raise "git clients only run in the #{GIT_LANE} lane of test/integration_plan.rb (this is #{lane}): " \
                'the in-process Rails server and the post-receive queue exist once per run'
        end

        RailsServer.ensure_running!
        wait_for_gate!
        push_redis.del(PUSH_QUEUE)
        @stack_ready = true
      end

      def push_redis
        @push_redis ||= begin
          url = URI(ENV.fetch('REDIS_URL', 'redis://localhost:6379'))
          url.path = "/#{PUSH_REDIS_DB}"
          Redis.new(url: url.to_s)
        end
      end

      private

      def wait_for_gate!
        60.times do
          TCPSocket.new('127.0.0.1', GATE_PORT).close
          return
        rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
          sleep 0.25
        end
        raise "integration http-gate is not listening on #{GATE_PORT} — see tmp/integration_gate_logs/http-gate.log"
      end
    end

    # ---- URLs -----------------------------------------------------------

    # user: nil = anonymous; token defaults to a fresh repo:write PAT of user;
    # username: what goes before the colon (the PAT owner's username by default)
    def git_url(repo, user: nil, token: nil, username: user&.username)
      path = repo.is_a?(String) ? repo : repo.path_with_namespace
      token ||= token_for(user, 'repo:write') if user
      credentials = token ? "#{ERB::Util.url_encode(username.to_s)}:#{ERB::Util.url_encode(token)}@" : ''
      "http://#{credentials}127.0.0.1:#{GATE_PORT}/#{path}.git"
    end

    # ---- commands ---------------------------------------------------------

    # Clones into a temp dir (removed at teardown); fails the case on error
    def git_clone(repo, user: alice, **url_options)
      result, work = clone_into_tmpdir(repo, user:, **url_options)
      assert result.success?, "git clone of #{repo_label(repo)} failed:\n#{result.output}"
      work
    end

    # The bare outcome, for the access-denied cases
    def git_clone_result(repo, user: alice, **url_options)
      clone_into_tmpdir(repo, user:, **url_options).first
    end

    # files: { path => content } (nil content removes the path). branch:
    # switches to it first — checked out from origin when it exists there,
    # created from the current HEAD otherwise. Returns the new commit sha.
    def git_commit(work, message:, files:, branch: nil)
      switch_branch(work, branch) if branch
      files.each do |path, content|
        full = File.join(work.dir, path)
        if content.nil?
          FileUtils.rm_f(full)
        else
          FileUtils.mkdir_p(File.dirname(full))
          File.write(full, content)
        end
      end
      git!(work, 'add', '--all')
      git!(work, 'commit', '--quiet', '--message', message)
      git!(work, 'rev-parse', 'HEAD').strip
    end

    def git_tag(work, name, message: "tag #{name}")
      git!(work, 'tag', '--annotate', name, '--message', message)
    end

    # refspecs default to the current branch. expect: :success | :failure is
    # asserted; the push events of an accepted push are processed before
    # this returns.
    def git_push(work, *refspecs, expect: :success)
      refspecs = ['HEAD'] if refspecs.empty?
      result = git(work, 'push', '--porcelain', 'origin', *refspecs)
      if expect == :success
        assert result.success?, "git push #{refspecs.join(' ')} to #{repo_label(work.repo)} failed:\n#{result.output}"
      else
        refute result.success?, "git push #{refspecs.join(' ')} to #{repo_label(work.repo)} was accepted:\n#{result.output}"
      end
      perform_push_events!
      result
    end

    def git_pull(work)
      git!(work, 'pull', '--ff-only', '--quiet')
    end

    # Any git subcommand in the working copy, as the working copy's user
    def git(work, *args)
      identity = ['-c', "user.name=#{work.user&.name || 'anonymous'}",
                  '-c', "user.email=#{work.user&.email || 'anonymous@example.com'}"]
      run_git(*identity, *args, chdir: work.dir)
    end

    def git!(work, *args)
      result = git(work, *args)
      assert result.success?, "git #{args.join(' ')} failed:\n#{result.output}"
      result.output
    end

    # Runs the Git::PostReceiveJobs the post-receive hook enqueued, exactly
    # as Sidekiq would (the ActiveJob payload the hook wrote).
    def perform_push_events!
      while (raw = GitClient.push_redis.lpop(PUSH_QUEUE))
        ActiveJob::Base.execute(JSON.parse(raw).fetch('args').first)
      end
    end

    # ---- plumbing -----------------------------------------------------------

    private

    def clone_into_tmpdir(repo, user:, **url_options)
      GitClient.ensure_stack!
      dir = Dir.mktmpdir('gitskiff-itest-clone-')
      (@working_copy_dirs ||= []) << dir
      result = run_git('clone', '--quiet', git_url(repo, user:, **url_options), dir)
      [result, WorkingCopy.new(dir:, repo:, user:)]
    end

    def switch_branch(work, branch)
      return if git(work, 'checkout', '--quiet', branch).success?

      git!(work, 'checkout', '--quiet', '-b', branch)
    end

    def run_git(*args, chdir: nil)
      options = chdir ? { chdir: } : {}
      output, status = Open3.capture2e(GIT_ENV, 'git', *GIT_CONFIG, *args, **options)
      Result.new(success: status.success?, output:)
    end

    def repo_label(repo) = repo.is_a?(String) ? repo : repo.path_with_namespace

    def remove_working_copies
      Array(@working_copy_dirs).each { |dir| FileUtils.rm_rf(dir) }
      @working_copy_dirs = nil
    end
  end
end
