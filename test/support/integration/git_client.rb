# frozen_string_literal: true

require 'net/http'
require 'open3'
require 'shellwords'
require 'socket'
require 'tmpdir'

# A real git client against the integration stack, entering through the
# integration nginx (Procfile.test) like clients enter through the gateway in
# production — see docs/testing/integration_test_plan.md §4. Included into
# IntegrationTests::TestCase.
#
# Cases clone and push over smart HTTP with a PAT embedded in the URL
# (http://<username>:<pat>@127.0.0.1:<nginx>/<namespace>/<repo>.git), the way
# users do, and over SSH through nginx's stream listener. Git LFS finds its
# endpoint from the remote URL, as for users. The whole production path
# answers: nginx (the production gateway config) → http-gate → the in-process
# Rails app (IntegrationTests::RailsServer: PAT scopes, repo permissions,
# team rules) → gitaly → pre-receive checks (forwarded by the internal-API
# stub: branch protection, push rules) -> post-receive. Rails persists one
# receipt per push; git_push drains pending receipts after the callback.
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
    # Client entry points (bin/integration-nginx)
    NGINX_PORT = ENV.fetch('INTEGRATION_NGINX_PORT', '9993').to_i
    NGINX_SSH_PORT = ENV.fetch('INTEGRATION_NGINX_SSH_PORT', '9992').to_i
    # The gates behind nginx: readiness checks and the cases that bypass
    # nginx on purpose
    GATE_PORT = ENV.fetch('INTEGRATION_GATE_PORT', '9996').to_i
    SSH_GATE_PORT = ENV.fetch('INTEGRATION_SSH_GATE_PORT', '9994').to_i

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
    WorkingCopy = Struct.new(:dir, :repo, :user, :ssh_command, keyword_init: true)

    def self.included(base)
      base.teardown :remove_working_copies
    end

    # Rails owns push receipts and the branch records they sync, so in the
    # git lane the Rails server answers post-receive before a case writes
    # anything — shared fixtures commit through gitaly before the first
    # clone, and without the server their writes leave no receipt.
    def start_git_stack
      lane = ENV['INTEGRATION_LANE']
      GitClient.ensure_stack! if lane.blank? || lane == GIT_LANE
    end

    # The lane of test/integration_plan.rb that owns the git client: the
    # RailsServer port and the push queue exist once per run
    GIT_LANE = 'git'

    class << self
      # Rails server up, gate reachable through nginx, no stale push events —
      # once per process
      def ensure_stack!
        return if @stack_ready

        lane = ENV['INTEGRATION_LANE']
        if lane.present? && lane != GIT_LANE
          raise "git clients only run in the #{GIT_LANE} lane of test/integration_plan.rb (this is #{lane}): " \
                'the in-process Rails server and the post-receive queue exist once per run'
        end

        RailsServer.ensure_running!
        wait_for_gate!
        wait_for_nginx!
        @stack_ready = true
      end

      def wait_for_ssh!
        60.times do
          TCPSocket.new('127.0.0.1', SSH_GATE_PORT).close
          return
        rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
          sleep 0.25
        end
        raise "integration ssh-gate is not listening on #{SSH_GATE_PORT} — see tmp/integration_ssh_gate_logs/ssh-gate.log"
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

      # nginx listening, and a request through it answered by the gate rather
      # than by nginx itself (502: the upstreams are unreachable, usually the
      # wrong container network for this platform). Up to a minute: the first
      # run pulls the nginx image.
      def wait_for_nginx!
        uri = URI("http://127.0.0.1:#{NGINX_PORT}/itest-nginx-probe/none.git/info/refs?service=git-upload-pack")
        response = nil
        240.times do
          response = Net::HTTP.get_response(uri)
          return unless nginx_error?(response)

          sleep 0.25
        rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL, Errno::ECONNRESET, EOFError
          sleep 0.25
        end
        detail = response ? "requests through it answer #{response.code} from nginx itself" : "nothing listens on #{NGINX_PORT}"
        raise "integration nginx is not ready: #{detail} — see tmp/integration_nginx_logs/nginx.log; " \
              'set INTEGRATION_NGINX_NETWORK=host|bridge if bin/integration-nginx picked the wrong container network'
      end

      # nginx's own error pages, as opposed to answers it proxied
      def nginx_error?(response)
        %w[502 503 504].include?(response.code) && response.body.to_s.include?('<center>nginx')
      end
    end

    # ---- URLs -----------------------------------------------------------

    # user: nil = anonymous; token defaults to a fresh repo:write PAT of user;
    # username: what goes before the colon (the PAT owner's username by default)
    def git_url(repo, user: nil, token: nil, username: user&.username)
      path = repo.is_a?(String) ? repo : repo.path_with_namespace
      token ||= token_for(user, 'repo:write') if user
      credentials = token ? "#{ERB::Util.url_encode(username.to_s)}:#{ERB::Util.url_encode(token)}@" : ''
      "http://#{credentials}127.0.0.1:#{NGINX_PORT}/#{path}.git"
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

    # A clone with extra git options, for the transport-feature cases:
    # config: one-off -c options placed before the subcommand (e.g.
    # 'protocol.version' => '0'), clone_flags: extra 'git clone' flags
    # (--depth=1, --filter=blob:none). Fails the case on error.
    def git_clone_with(repo, clone_flags = [], config: {}, user: alice, **url_options)
      GitClient.ensure_stack!
      dir = Dir.mktmpdir('gitskiff-itest-clone-')
      (@working_copy_dirs ||= []) << dir
      global = config.flat_map { |key, value| [ '-c', "#{key}=#{value}" ] }
      result = run_git(*global, 'clone', '--quiet', *clone_flags, git_url(repo, user:, **url_options), dir)
      assert result.success?, "git clone #{clone_flags.join(' ')} of #{repo_label(repo)} failed:\n#{result.output}"
      WorkingCopy.new(dir:, repo:, user:)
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
          File.binwrite(full, content)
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
      refspecs = [ 'HEAD' ] if refspecs.empty?
      result = git(work, 'push', '--porcelain', 'origin', *refspecs)
      if expect == :success
        assert result.success?, "git push #{refspecs.join(' ')} to #{repo_label(work.repo)} failed:\n#{result.output}"
      else
        refute result.success?, "git push #{refspecs.join(' ')} to #{repo_label(work.repo)} was accepted:\n#{result.output}"
      end
      perform_push_events!(work.repo)
      result
    end

    def git_pull(work)
      git!(work, 'pull', '--ff-only', '--quiet')
    end

    # Any git subcommand in the working copy, as the working copy's user
    def git(work, *args)
      identity = [ '-c', "user.name=#{work.user&.name || 'anonymous'}",
                  '-c', "user.email=#{work.user&.email || 'anonymous@example.com'}" ]
      env = work.ssh_command ? { 'GIT_SSH_COMMAND' => work.ssh_command } : {}
      run_git(*identity, *args, chdir: work.dir, env:)
    end

    def git!(work, *args)
      result = git(work, *args)
      assert result.success?, "git #{args.join(' ')} failed:\n#{result.output}"
      result.output
    end

    # SSH enters through nginx's stream listener (production: port 22) to the
    # ssh-gate, which has an ephemeral host key generated by Procfile.test.
    # Cases provide a generated user key so no developer SSH agent or ~/.ssh
    # configuration is consulted.
    def ssh_clone(repo, private_key:)
      GitClient.ensure_stack!
      GitClient.wait_for_ssh!
      dir = Dir.mktmpdir('gitskiff-itest-ssh-clone-')
      (@working_copy_dirs ||= []) << dir
      command = Shellwords.join([
        'ssh', '-F', File::NULL, '-i', private_key, '-p', NGINX_SSH_PORT.to_s,
        '-o', 'IdentitiesOnly=yes', '-o', 'StrictHostKeyChecking=no',
        '-o', 'UserKnownHostsFile=/dev/null', '-o', 'LogLevel=ERROR'
      ])
      url = "ssh://git@127.0.0.1:#{NGINX_SSH_PORT}/#{repo.path_with_namespace}.git"
      result = run_git('clone', '--quiet', url, dir, env: { 'GIT_SSH_COMMAND' => command })
      assert result.success?, "ssh clone of #{repo.path_with_namespace} failed:\n#{result.output}"
      WorkingCopy.new(dir:, repo:, user: nil, ssh_command: command)
    end

    def git_lfs_track(work, pattern)
      installed = git(work, 'lfs', 'install', '--local')
      assert installed.success?, "git lfs install failed:\n#{installed.output}"
      result = git(work, 'lfs', 'track', pattern)
      assert result.success?, "git lfs track failed:\n#{result.output}"
      git!(work, 'add', '.gitattributes')
    end

    def git_lfs_ls_files(work)
      result = git(work, 'lfs', 'ls-files')
      assert result.success?, "git lfs ls-files failed:\n#{result.output}"
      result.output
    end

    def git_lfs_pull(work)
      result = git(work, 'lfs', 'pull')
      assert result.success?, "git lfs pull failed:\n#{result.output}"
      result.output
    end

    # Drain durable Rails receipts of +repo+ (its fixture writes included).
    # No custom Go/Redis Sidekiq encoding. Other lanes' web writes reach this
    # lane's Rails server too, so their receipts are left alone.
    def perform_push_events!(repo)
      GitPushReceipt.where(status: 'pending', gl_repository: repo.gl_repository).find_each do |receipt|
        Gitskiff::SafeRequestStore.begin!
        Gitskiff::SafeRequestStore.clear!
        Gitskiff::SafeRequestStore[:sidekiq_job] = true
        begin
          Git::PostReceiveJob.perform_now(receipt.id)
        ensure
          Gitskiff::SafeRequestStore.end!
          Gitskiff::SafeRequestStore.clear!
        end
      end
    end

    # ---- plumbing -----------------------------------------------------------

    private

    def clone_into_tmpdir(repo, user:, **url_options)
      GitClient.ensure_stack!
      dir = Dir.mktmpdir('gitskiff-itest-clone-')
      (@working_copy_dirs ||= []) << dir
      result = run_git('clone', '--quiet', git_url(repo, user:, **url_options), dir)
      [ result, WorkingCopy.new(dir:, repo:, user:) ]
    end

    def switch_branch(work, branch)
      return if git(work, 'checkout', '--quiet', branch).success?

      git!(work, 'checkout', '--quiet', '-b', branch)
    end

    def run_git(*args, chdir: nil, env: {})
      options = chdir ? { chdir: } : {}
      output, status = Open3.capture2e(GIT_ENV.merge(env), 'git', *GIT_CONFIG, *args, **options)
      Result.new(success: status.success?, output:)
    end

    def repo_label(repo) = repo.is_a?(String) ? repo : repo.path_with_namespace

    def remove_working_copies
      Array(@working_copy_dirs).each { |dir| FileUtils.rm_rf(dir) }
      @working_copy_dirs = nil
    end
  end
end
