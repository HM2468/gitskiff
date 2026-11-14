# frozen_string_literal: true

module EventBus
  module Serializers
    class RepoPushSerializer < Base
      private

      def build_subject
        if event.metadata['push_data']
          data = event.metadata['push_data']
          return { 'type' => 'Push', 'ref' => data['ref'], 'before' => data['before'], 'after' => data['after'],
            'created' => GitObject.blank_ref?(data['before']), 'deleted' => GitObject.blank_ref?(data['after']),
            'commits' => data['commits'] || [], 'head_commit' => Array(data['commits']).first,
            'total_count' => data['total_commits_count'].to_i, 'total_commits_count' => data['total_commits_count'].to_i,
            'repo' => Entities::RepoEntity.build(event.subject.subject) }
        end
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
          'total_commits_count' => push_event.try(:commits_count).to_i,
          'repo'        => Entities::RepoEntity.build(repo)
        }
      end

      def build_commits(repo, push_event)
        return Array(push_event.event_data[:commits]).map { |commit| commit.deep_stringify_keys } if push_event.event_data.key?(:commits)
        return [] if push_event.rm_ref?
        return [] if push_event.new_ref?

        raw = repo.repository.commits_between(push_event.commit_from, push_event.commit_to)
        raw.first(20).map { |c| Entities::CommitEntity.build(repo, c) }.compact
      rescue
        []
      end
    end
  end
end
