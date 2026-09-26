# frozen_string_literal: true

module EventBus
  module Serializers
    class RepoPushSerializer < Base
      private

      def build_subject
        push_event = event.subject
        return nil unless push_event

        repo = push_event.repo
        commits = build_commits(repo, push_event)

        {
          'type'        => 'Push',
          'ref'         => push_event.event_data[:ref],
          'before'      => push_event.try(:commit_from),
          'after'       => push_event.try(:commit_to),
          'created'     => push_event.try(:new_ref?),
          'deleted'     => push_event.try(:rm_ref?),
          'commits'     => commits,
          'head_commit' => commits.first,
          'total_count' => push_event.try(:commits_count).to_i,
          'repo'        => Entities::RepoEntity.build(repo)
        }
      end

      def build_commits(repo, push_event)
        return [] if push_event.rm_ref?
        return [] if push_event.new_ref?

        raw = repo.repository.commits_between(push_event.commit_from, push_event.commit_to)
        raw.first(Event::COMMITS_LIMIT).map { |c| Entities::CommitEntity.build(repo, c) }.compact
      rescue
        []
      end
    end
  end
end
