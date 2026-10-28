# frozen_string_literal: true

# Writes the demo knowledge-base documents (db/seeds/demo/04_knowledge_base.rb),
# uploads the demo avatars to MinIO (db/seeds/demo/05_avatars.rb) and creates
# the empty demo repository (db/seeds/demo/06_gitskiff_repo.rb) once the app
# server is up.
#
# The documents are git-backed: Gitaly runs hooks that call back into the
# Rails internal API, so they cannot be written while db:migrate runs (no app
# server yet, and in docker Gitaly may still be starting); MinIO may not be
# up yet either. Both steps are idempotent, so a retry redoes neither. `seeder:demo`
# leaves a pending marker in ar_internal_metadata; Puma's after_booted hook
# (config/puma.rb, docker/rails/puma.rb) calls start_if_pending, which writes
# them in a background thread, retrying until Gitaly and MinIO answer, and
# clears the marker when done. No Sidekiq involved.
module Seeder
  class DemoKnowledgeBase
    PENDING_KEY = 'gitskiff_demo_kb_pending_at'
    ATTEMPTS    = 30
    RETRY_DELAY = 10 # seconds
    # pg_try_advisory_lock key: one writer when several app servers boot at once
    LOCK_ID     = 0x6b6264656d6f

    class << self
      def mark_pending!
        metadata[PENDING_KEY] = Time.current.iso8601
      end

      # Returns at once; never raises into Puma's boot
      def start_if_pending
        Thread.new do
          ATTEMPTS.times do |attempt|
            # One executor per attempt, so a sleeping retry never blocks code reloading
            done = Rails.application.executor.wrap { attempt!(attempt) }
            break if done

            sleep RETRY_DELAY
          end
        end
      end

      # Writes the documents and avatars now: needs the app server, Gitaly and MinIO running
      def run!
        dir = Rails.root.join('db/seeds/demo')
        load dir.join('00_context.rb')
        # Each step runs even when another fails, so a Gitaly problem does
        # not hold back the avatars or a MinIO problem the documents
        errors = %w[04_knowledge_base 05_avatars 06_gitskiff_repo].filter_map do |name|
          load dir.join("#{name}.rb")
          nil
        rescue StandardError => e
          "#{name}: #{e.class}: #{e.message}"
        end
        raise errors.join('; ') if errors.any?

        # InternalMetadata has no per-key delete: blank means done
        metadata[PENDING_KEY] = ''
      end

      private

      # true when there is nothing left to do (written, or another server has it)
      def attempt!(attempt)
        return true if metadata[PENDING_KEY].blank?

        connection = ActiveRecord::Base.connection
        return true unless connection.get_advisory_lock(LOCK_ID)

        begin
          run! if metadata[PENDING_KEY].present?
          true
        ensure
          connection.release_advisory_lock(LOCK_ID)
        end
      rescue StandardError => e
        Rails.logger.warn("[demo knowledge base] attempt #{attempt + 1}/#{ATTEMPTS} failed: #{e.class}: #{e.message}")
        false
      end

      def metadata
        ActiveRecord::Base.connection_pool.internal_metadata
      end
    end
  end
end
