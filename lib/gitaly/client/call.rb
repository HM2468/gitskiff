# frozen_string_literal: true

module Gitaly
  module Client
    class Call
      def initialize(storage, service, rpc, request, remote_storage, timeout)
        @storage = storage
        @service = service
        @rpc = rpc
        @request = request
        @remote_storage = remote_storage
        @timeout = timeout
        @duration = 0
      end

      def call(&block)
        response = recording_request do
          Gitaly::Client.execute(@storage, @service, @rpc, @request, remote_storage: @remote_storage, timeout: @timeout, &block)
        end

        if response.is_a?(Enumerator)
          # When the given response is an enumerator (coming from streamed
          # responses), we wrap it in order to properly measure the stream
          # consumption as it happens.
          #
          # store_timings is not called in that scenario as needs to be
          # handled lazily in the custom Enumerator context.
          instrument_stream(response)
        else
          store_timings
          response
        end
      rescue StandardError => err
        store_timings
        raise err
      end

      private

      def instrument_stream(response)
        Enumerator.new do |yielder|
          begin
            loop do
              value = recording_request { response.next }

              yielder.yield(value)
            end
          ensure
            store_timings
          end
        end
      end

      def recording_request
        @start = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        yield
      ensure
        @duration += Process.clock_gettime(Process::CLOCK_MONOTONIC) - @start
      end

      def store_timings
        Gitaly::Client.add_query_time(@duration)

        return unless Rails.env.test?
        # return unless Gitskiff::PerformanceBar.enabled_for_request?

        request_hash = @request.is_a?(Google::Protobuf::MessageExts) ? @request.to_h : {}

        Gitaly::Client.add_call_details(
          start: @start,
          feature: "#{@service}##{@rpc}",
          duration: @duration,
          request: request_hash,
          rpc: @rpc,
          backtrace: Gitskiff::BacktraceCleaner.clean_backtrace(caller)
        )
      end
    end
  end
end
