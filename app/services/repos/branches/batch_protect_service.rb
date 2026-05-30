# frozen_string_literal: true

module Repos
  module Branches
    # Applies a protection type to multiple branches in a background job.
    #
    # The typical flow:
    #   1. Controller calls #enqueue_worker → validates preconditions, kicks off BatchBranchesWorker
    #   2. Worker calls #run_worker → iterates branches, calls UpdateService per branch
    #   3. UI polls #progress to show a live status bar
    #
    # Progress is stored in Rails cache with a 6-hour TTL.
    #
    # Usage:
    #   svc = Repos::Branches::BatchProtectService.new(repo, current_user, branch_names, options)
    #   result = svc.enqueue_worker   # => ServiceResponse
    #   svc.run_worker                # called by BatchBranchesWorker
    #   svc.progress                  # => { status: 'doing', total_count: 10, ... }
    class BatchProtectService < Service::RepoBase
      STATUS_DOING = 'doing'
      STATUS_DONE  = 'done'
      STATUS_NONE  = 'none'

      def initialize(repo, current_user, branch_names = nil, options = nil)
        super(repo, current_user)
        @branch_names = branch_names
        @options      = options
      end

      # Validates no job is already running, then enqueues the background worker.
      def enqueue_worker
        raise Service::BusinessError, I18n.t('repos.branches.errors.batch_already_running') unless idle?

        write_cache(status: STATUS_DOING, total_count: @branch_names.size,
                    success_count: 0, failed_count: 0)
        Branch::BatchProtectJob.perform_later(repo.id, current_user.id, @branch_names, @options)
        success
      rescue Service::Error => ex
        write_cache(status: STATUS_DONE)
        error(ex.message)
      rescue => ex
        write_cache(status: STATUS_DONE)
        error(ex.message)
      end

      # Executes the batch update synchronously; called from within the worker.
      def run_worker
        return unless worker_args_present?

        success_count = 0
        failed_count  = 0
        error_info    = {}

        @branch_names.each do |branch_name|
          result = Repos::Branches::UpdateService.new(repo, current_user, branch_name:)
                                               .call(type: @options['type'])
          if result.success?
            success_count += 1
          else
            failed_count += 1
            error_info[branch_name] = result.message
          end

          write_cache(
            status:        STATUS_DOING,
            total_count:   @branch_names.size,
            success_count:,
            failed_count:,
            error_info:
          )
        end

        write_cache(status: STATUS_DONE)
      end

      # Returns the current progress hash from cache.
      def progress
        read_cache
      end

      private

      def worker_args_present?
        @options&.[]('type').present? && repo.present? && current_user.present? && @branch_names.present?
      end

      def idle?
        info = read_cache
        info.blank? || [ STATUS_DONE, STATUS_NONE ].include?(info[:status])
      end

      def cache_key
        # Typo 'bratch' preserved from legacy key to avoid invalidating in-flight jobs.
        "bratch_update_branch:#{repo.id}:#{current_user.id}"
      end

      def write_cache(info)
        Rails.cache.write(cache_key, read_cache.merge(info), expires_in: 6.hours)
      end

      def read_cache
        Rails.cache.read(cache_key) || {}
      end
    end
  end
end
