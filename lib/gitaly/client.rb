# frozen_string_literal: true

require 'base64'

require 'gitaly/proto'

module Gitaly
  module Client
    class TooManyInvocationsError < StandardError
      attr_reader :call_site, :invocation_count, :max_call_stack

      def initialize(call_site, invocation_count, max_call_stack, most_invoked_stack)
        @call_site = call_site
        @invocation_count = invocation_count
        @max_call_stack = max_call_stack
        stacks = most_invoked_stack.join('\n') if most_invoked_stack

        msg = "Gitaly::Client##{call_site} called #{invocation_count} times from single request. Potential n+1?"
        msg = "#{msg}\nThe following call site called into Gitaly #{max_call_stack} times:\n#{stacks}\n" if stacks

        super(msg)
      end
    end

    PEM_REGEX = /\-+BEGIN CERTIFICATE\-+.+?\-+END CERTIFICATE\-+/m.freeze

    MAXIMUM_GITALY_CALLS = 15
    QUERY_TIME_PRECISION = 6 # microseconds
    CLIENT_NAME = (Gitskiff::Runtime.sidekiq? ? 'gitskiff-sidekiq' : 'gitskiff-web').freeze
    GITALY_METADATA_FILENAME = '.gitaly-metadata'

    MUTEX = Mutex.new

    def self.stub(name, storage)
      MUTEX.synchronize do
        @stubs ||= {}
        @stubs[storage] ||= {}
        @stubs[storage][name] ||= begin
          klass = stub_class(name)
          addr = stub_address(storage)
          creds = stub_creds(storage)
          klass.new(addr, creds, interceptors:, channel_args:)
        end
      end
    end

    def self.interceptors
      []
      # return [] unless Labkit::Tracing.enabled?

      # [Labkit::Tracing::GRPC::ClientInterceptor.instance]
    end
    private_class_method :interceptors

    def self.channel_args
      # These values match the go Gitaly client
      {
        'grpc.keepalive_time_ms': 20000,
        'grpc.keepalive_permit_without_calls': 1
      }
    end
    private_class_method :channel_args

    def self.stub_cert_paths
      cert_paths = Dir["#{OpenSSL::X509::DEFAULT_CERT_DIR}/*"]
      cert_paths << OpenSSL::X509::DEFAULT_CERT_FILE if File.exist? OpenSSL::X509::DEFAULT_CERT_FILE
      cert_paths
    end

    def self.stub_certs
      return @certs if @certs

      @certs = stub_cert_paths.flat_map do |cert_file|
        File.read(cert_file).scan(PEM_REGEX).map do |cert|
          begin
            OpenSSL::X509::Certificate.new(cert).to_pem
          rescue OpenSSL::OpenSSLError => e
            Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}, certs_file: #{cert_file}"
            nil
          end
        end.compact
      end.uniq.join("\n")
    end

    def self.stub_creds(storage)
      if URI(address(storage)).scheme == 'tls'
        GRPC::Core::ChannelCredentials.new stub_certs
      else
        :this_channel_is_insecure
      end
    end

    def self.stub_class(name)
      service_modules.fetch(name.to_s) do
        raise "no Gitaly service module found for #{name.inspect}"
      end.const_get(:Stub, false)
    end

    # Maps the snake_case service key (as used in Gitaly::Client.call) to its
    # Gitaly:: module. Built from Gitaly's own constants (via #underscore)
    # instead of guessing the reverse of #camelcase, since a couple of
    # service names carry all-caps abbreviations (SmartHTTPService,
    # SSHService) that #camelcase can't round-trip: 'smart_http_service'.camelcase
    # => 'SmartHttpService', which doesn't exist — the real constant is
    # 'SmartHTTPService'.
    def self.service_modules
      @service_modules ||= Gitaly.constants.each_with_object({}) do |const_name, memo|
        mod = Gitaly.const_get(const_name, false)
        next unless mod.is_a?(Module) && mod.const_defined?(:Stub, false)

        memo[const_name.to_s.underscore] = mod
      end
    end
    private_class_method :service_modules

    def self.stub_address(storage)
      address(storage).sub(%r{^tcp://|^tls://}, '')
    end

    def self.clear_stubs!
      MUTEX.synchronize do
        @stubs = nil
      end
    end

    # def self.random_storage
    #   Gitskiff.config.repositories.storages.keys.sample
    # end

    def self.address(storage)
      if Rails.env.test?
        params = Gitskiff.config.repositories.storages[storage]
        raise "storage not found: #{storage.inspect}" if params.nil?

        address = params['gitaly_address']
      else
        address = "tcp://#{storage}:#{Settings.gitaly.port}"
      end

      unless address.present?
        raise "storage #{storage.inspect} is missing a gitaly_address"
      end

      unless URI(address).scheme.in?(%w[tcp unix tls])
        raise "Unsupported Gitaly address: #{address.inspect} does not use URL scheme 'tcp' or 'unix' or 'tls'"
      end

      address
    end

    def self.address_metadata(storage)
      Base64.strict_encode64(JSON.dump(storage => connection_data(storage)))
    end

    def self.connection_data(storage)
      { 'address' => address(storage), 'token' => token(storage) }
    end

    # All Gitaly RPC call sites should use Gitaly::Client.call. This method
    # makes sure that per-request authentication headers are set.
    #
    # This method optionally takes a block which receives the keyword
    # arguments hash 'kwargs' that will be passed to gRPC. This allows the
    # caller to modify or augment the keyword arguments. The block must
    # return a hash.
    #
    # For example:
    #
    # Gitaly::Client.call(storage, service, rpc, request) do |kwargs|
    #   kwargs.merge(deadline: Time.current + 10)
    # end
    #
    # The optional remote_storage keyword argument is used to enable
    # inter-gitaly calls. Say you have an RPC that needs to pull data from
    # one repository to another. For example, to copy a repository while
    # importing it from a local URL. In that case you would send an RPC call
    # to the Gitaly server hosting the destination, and in the request, you
    # would tell that Gitaly server to pull Git data from the source. How
    # does that Gitaly server connect to the Gitaly server the source lives
    # on? This is the problem `remote_storage:` solves: it adds address and
    # authentication information to the call, as gRPC metadata (under the `gitaly-servers` header). The request would say
    # "pull from repo X on gitaly-2". In the Ruby code you pass
    # `remote_storage: 'gitaly-2'`. And then the metadata would say
    # "gitaly-2 is at network address tcp://10.0.1.2:8075".
    #
    def self.call(storage, service, rpc, request, remote_storage: nil, timeout: default_timeout, &block)
      Gitaly::Client::Call.new(storage, service, rpc, request, remote_storage, timeout).call(&block)
    end

    def self.execute(storage, service, rpc, request, remote_storage:, timeout:)
      enforce_gitaly_request_limits(:call)
      Gitskiff::RequestContext.instance.ensure_deadline_not_exceeded!

      kwargs = request_kwargs(storage, timeout: timeout.to_f, remote_storage:)
      kwargs = yield(kwargs) if block_given?

      stub(service, storage).__send__(rpc, request, kwargs) # rubocop:disable GitskiffSecurity/PublicSend
    end

    def self.query_time
      query_time = Gitskiff::SafeRequestStore[:gitaly_query_time] || 0
      query_time.round(QUERY_TIME_PRECISION)
    end

    def self.add_query_time(duration)
      return unless Gitskiff::SafeRequestStore.active?

      Gitskiff::SafeRequestStore[:gitaly_query_time] ||= 0
      Gitskiff::SafeRequestStore[:gitaly_query_time] += duration
    end

    def self.current_transaction_labels
      {}
    end
    private_class_method :current_transaction_labels

    # For some time related tasks we can't rely on `Time.current` since it will be
    # affected by Timecop in some tests, and the clock of some gitaly-related
    # components (grpc's c-core and gitaly server) use system time instead of
    # timecop's time, so tests will fail.
    # `Time.at(Process.clock_gettime(Process::CLOCK_REALTIME))` will circumvent
    # timecop.
    def self.real_time
      Time.zone.at(Process.clock_gettime(Process::CLOCK_REALTIME))
    end
    private_class_method :real_time

    def self.authorization_token(storage)
      token = token(storage).to_s
      ticketd_at = real_time.to_i.to_s
      hmac = OpenSSL::HMAC.hexdigest(OpenSSL::Digest::SHA256.new, token, ticketd_at)

      "v2.#{hmac}.#{ticketd_at}"
    end
    private_class_method :authorization_token

    def self.request_kwargs(storage, timeout:, remote_storage: nil)
      metadata = {
        'authorization' => "Bearer #{authorization_token(storage)}",
        'client_name' => CLIENT_NAME
      }

      feature_stack = Thread.current[:gitaly_feature_stack]
      feature = feature_stack && feature_stack[0]
      metadata['call_site'] = feature.to_s if feature
      metadata['gitaly-servers'] = address_metadata(remote_storage) if remote_storage
      metadata['x-gitskiff-correlation-id'] = Gitskiff::RequestContext.instance.request_id if Gitskiff::RequestContext.instance.request_id
      metadata['gitaly-session-id'] = session_id
      # metadata.merge!(Feature::Gitaly.server_feature_flags)

      deadline_info = request_deadline(timeout)
      metadata.merge!(deadline_info.slice(:deadline_type))

      { metadata:, deadline: deadline_info[:deadline] }
    end

    def self.request_deadline(timeout)
      # timeout being 0 means the request is allowed to run indefinitely.
      # We can't allow that inside a request, but this won't count towards Gitaly
      # error budgets
      regular_deadline = real_time.to_i + timeout if timeout > 0

      return { deadline: regular_deadline } if Sidekiq.server?
      return { deadline: regular_deadline } unless Gitskiff::RequestContext.instance.request_deadline

      limited_deadline = [ regular_deadline, Gitskiff::RequestContext.instance.request_deadline ].compact.min
      limited = limited_deadline < regular_deadline

      { deadline: limited_deadline, deadline_type: limited ? 'limited' : 'regular' }
    end
    private_class_method :request_deadline

    def self.session_id
      Gitskiff::SafeRequestStore[:gitaly_session_id] ||= SecureRandom.uuid
    end

    # gitaly's [auth] token is GITSKIFF_INTERNAL_TOKEN (see
    # golang/gitaly/gitaly.toml.tmpl), shared by every storage node.
    def self.token(_storage)
      Settings.gitskiff.internal_token
    end

    # Ensures that Gitaly is not being abuse through n+1 misuse etc
    def self.enforce_gitaly_request_limits(call_site)
      # Only count limits in request-response environments
      return unless Gitskiff::SafeRequestStore.active?

      # This is this actual number of times this call was made. Used for information purposes only
      actual_call_count = increment_call_count("gitaly_#{call_site}_actual")

      return unless enforce_gitaly_request_limits?

      # Check if this call is nested within a allow_n_plus_1_calls
      # block and skip check if it is
      return if get_call_count(:gitaly_call_count_exception_block_depth) > 0

      # This is the count of calls outside of a `allow_n_plus_1_calls` block
      # It is used for enforcement but not statistics
      permitted_call_count = increment_call_count("gitaly_#{call_site}_permitted")

      count_stack

      return if permitted_call_count <= MAXIMUM_GITALY_CALLS

      raise TooManyInvocationsError.new(call_site, actual_call_count, max_call_count, max_stacks)
    end

    def self.enforce_gitaly_request_limits?
      # We typically don't want to enforce request limits in production
      # However, we have some production-like test environments, i.e., ones
      # where `Rails.env.production?` returns `true`. We do want to be able to
      # check if the limit is being exceeded while testing in those environments
      # In that case we can use a feature flag to indicate that we do want to
      # enforce request limits.
      # return true if Feature::Gitaly.enabled?('enforce_requests_limits')

      # The n+1 guard targets web request-response cycles only. Sidekiq also
      # runs with an active SafeRequestStore, but jobs
      # legitimately fan out over many refs/PRs per push, so a fixed per-job
      # cap would abort them mid-way.
      return false if Gitskiff::Runtime.sidekiq?
      return false if Gitskiff::SafeRequestStore[:sidekiq_job]

      !(Rails.env.production? || ENV['GITALY_DISABLE_REQUEST_LIMITS'])
    end
    private_class_method :enforce_gitaly_request_limits?

    def self.allow_n_plus_1_calls
      return yield unless Gitskiff::SafeRequestStore.active?

      begin
        increment_call_count(:gitaly_call_count_exception_block_depth)
        yield
      ensure
        decrement_call_count(:gitaly_call_count_exception_block_depth)
      end
    end

    # Normally a FindCommit RPC will cache the commit with its SHA
    # instead of a ref name, since it's possible the branch is mutated
    # afterwards. However, for read-only requests that never mutate the
    # branch, this method allows caching of the ref name directly.
    def self.allow_ref_name_caching
      return yield unless Gitskiff::SafeRequestStore.active?
      return yield if ref_name_caching_allowed?

      begin
        Gitskiff::SafeRequestStore[:allow_ref_name_caching] = true
        yield
      ensure
        Gitskiff::SafeRequestStore[:allow_ref_name_caching] = false
      end
    end

    def self.ref_name_caching_allowed?
      Gitskiff::SafeRequestStore[:allow_ref_name_caching]
    end

    def self.get_call_count(key)
      Gitskiff::SafeRequestStore[key] || 0
    end
    private_class_method :get_call_count

    def self.increment_call_count(key)
      Gitskiff::SafeRequestStore[key] ||= 0
      Gitskiff::SafeRequestStore[key] += 1
    end
    private_class_method :increment_call_count

    # A job run inline within the block clears the request store, counter included
    def self.decrement_call_count(key)
      Gitskiff::SafeRequestStore[key] -= 1 if Gitskiff::SafeRequestStore[key]
    end
    private_class_method :decrement_call_count

    # Returns the of the number of Gitaly calls made for this request
    def self.get_request_count
      get_call_count('gitaly_call_actual')
    end

    def self.reset_counts
      return unless Gitskiff::SafeRequestStore.active?

      Gitskiff::SafeRequestStore['gitaly_call_actual'] = 0
      Gitskiff::SafeRequestStore['gitaly_call_permitted'] = 0
    end

    def self.add_call_details(details)
      return unless Gitskiff::SafeRequestStore.active?

      Gitskiff::SafeRequestStore['gitaly_call_details'] ||= []
      Gitskiff::SafeRequestStore['gitaly_call_details'] << details
    end

    def self.list_call_details
      return [] unless Rails.env.test?
      # return [] unless Gitskiff::PerformanceBar.enabled_for_request?

      Gitskiff::SafeRequestStore['gitaly_call_details'] || []
    end

    def self.timestamp(time)
      Google::Protobuf::Timestamp.new(seconds: time.to_i)
    end

    # The default timeout on all Gitaly calls
    def self.default_timeout
      timeout(:gitaly_timeout_default)
    end

    def self.fast_timeout
      timeout(:gitaly_timeout_fast)
    end

    def self.medium_timeout
      timeout(:gitaly_timeout_medium)
    end

    def self.max_timeout
      timeout(:gitaly_timeout_max)
    end

    def self.long_timeout
      if Gitskiff::Runtime.web_server?
        default_timeout
      else
        max_timeout
      end
    end

    def self.filesystem_id(storage)
      Gitaly::Client::ServerService.new(storage).storage_info&.filesystem_id
    end

    def self.filesystem_disk_available(storage)
      Gitaly::Client::ServerService.new(storage).storage_disk_statistics&.available
    end

    def self.filesystem_disk_used(storage)
      Gitaly::Client::ServerService.new(storage).storage_disk_statistics&.used
    end

    GITALY_TIMEOUT = {
      gitaly_timeout_max: 7200,
      gitaly_timeout_default: 115,
      gitaly_timeout_medium: 35,
      gitaly_timeout_fast: 15
    }

    def self.timeout(timeout_name)
      GITALY_TIMEOUT[timeout_name]
    end
    private_class_method :timeout

    # Count a stack. Used for n+1 detection
    def self.count_stack
      return unless Gitskiff::SafeRequestStore.active?

      stack_string = Gitskiff::BacktraceCleaner.clean_backtrace(caller).drop(1).join("\n")

      Gitskiff::SafeRequestStore[:stack_counter] ||= Hash.new

      count = Gitskiff::SafeRequestStore[:stack_counter][stack_string] || 0
      Gitskiff::SafeRequestStore[:stack_counter][stack_string] = count + 1
    end
    private_class_method :count_stack

    # Returns a count for the stack which called Gitaly the most times. Used for n+1 detection
    def self.max_call_count
      return 0 unless Gitskiff::SafeRequestStore.active?

      stack_counter = Gitskiff::SafeRequestStore[:stack_counter]
      return 0 unless stack_counter

      stack_counter.values.max
    end
    private_class_method :max_call_count

    # Returns the stacks that calls Gitaly the most times. Used for n+1 detection
    def self.max_stacks
      return unless Gitskiff::SafeRequestStore.active?

      stack_counter = Gitskiff::SafeRequestStore[:stack_counter]
      return unless stack_counter

      max = max_call_count
      return if max.zero?

      stack_counter.select { |_, v| v == max }.keys
    end
    private_class_method :max_stacks
  end
end
