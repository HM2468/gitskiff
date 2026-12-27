# frozen_string_literal: true

module Gitaly
  module Client
    # Meant for extraction of server data, and later maybe to perform misc task
    #
    # Not meant for connection logic, look in Gitaly::Client
    class ServerService
      def initialize(storage)
        @storage = storage
      end

      def info
        Gitaly::Client.call(@storage, :server_service, :server_info, Gitaly::ServerInfoRequest.new, timeout: Gitaly::Client.fast_timeout)
      end

      def disk_statistics
        Gitaly::Client.call(@storage, :server_service, :disk_statistics, Gitaly::DiskStatisticsRequest.new, timeout: Gitaly::Client.fast_timeout)
      end

      def storage_info
        storage_specific(info)
      end

      def storage_disk_statistics
        storage_specific(disk_statistics)
      end

      private

      def storage_specific(response)
        response.storage_statuses.find { |status| status.storage_name == @storage }
      end
    end
  end
end
