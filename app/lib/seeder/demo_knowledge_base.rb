# frozen_string_literal: true

# Writes the demo knowledge-base documents (db/seeds/demo/04_knowledge_base.rb)
# once the app server is up.
#
# The documents are git-backed: Gitaly runs hooks that call back into the
# Rails internal API, so they cannot be written while db:migrate runs (no app
# server yet, and in docker Gitaly may still be starting). `seeder:demo`
# leaves a pending marker in ar_internal_metadata; Puma's after_booted hook
# (config/puma.rb, docker/rails/puma.rb) calls start_if_pending, which writes
# the documents in a background thread, retrying until Gitaly answers, and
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

      # Writes the documents now: needs the app server and Gitaly running
      def run!
        dir = Rails.root.join('db/seeds/demo')
        load dir.join('00_context.rb')
        load dir.join('04_knowledge_base.rb')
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
