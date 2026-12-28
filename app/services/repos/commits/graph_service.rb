# frozen_string_literal: true

module Repos
  module Commits
    class GraphService < Service::RepoBase
      LIMIT = 100

      def call
        if (cursor = params[:cursor].presence)
          state = verifier.verified(cursor) if cursor.is_a?(String)
          unless state && state[0] == repo.id && (params[:ref].blank? || state[1] == params[:ref])
            return error(I18n.t('repos.commits.graph.invalid_cursor'), http_status: 400)
          end
          _, ref, revision, offset, lanes = state
        else
          ref = params[:ref].presence || repo.default_branch
          revision = ref
          offset = 0
          lanes = []
        end

        head = repository.commit(revision) if revision.present?
        return error(I18n.t('repos.commits.graph.ref_not_found'), http_status: 404) if revision.present? && !head

        commits = head ? Array(repository.commits(head.id, limit: LIMIT + 1, offset:, order: 'topo')) : []
        truncated = commits.length > LIMIT
        rows = layout(commits.first(LIMIT), lanes)
        next_cursor = verifier.generate([ repo.id, ref, head.id, offset + rows.length, lanes ]) if truncated
        success(payload: { ref:, truncated:, commits: rows, next_cursor: })
      end

      private

      def verifier
        Rails.application.message_verifier(:commit_graph)
      end

      def layout(commits, lanes)
        # A lane holds the next parent expected on that line. Keep open
        # lanes in place so their lines join across adjacent rows.
        commits.map do |commit|
          lane = lanes.index(commit.id) || lanes.index(nil) || lanes.length
          incoming = lanes.each_index.select { |index| lanes[index] }
          lanes[lane] = nil
          parent_lanes = commit.parent_ids.map.with_index do |parent, position|
            index = lanes.index(parent) || (position.zero? ? lane : lanes.index(nil) || lanes.length)
            lanes[index] = parent
            index
          end
          lanes.pop while !lanes.empty? && lanes.last.nil?

          {
            id: commit.id, parent_ids: commit.parent_ids, title: commit.title, message: commit.safe_message,
            author_name: commit.author_name, committed_at: commit.committed_date,
            lane:, incoming:, parent_lanes:
          }
        end
      end
    end
  end
end
