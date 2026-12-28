# frozen_string_literal: true

module Webhooks
  module V1
    # Whitelist projections from the internal event payload (string-keyed
    # hashes built by EventBus::Serializers) to the public v1 webhook format.
    # Only fields listed here are ever sent; new internal fields stay private
    # until they are added here and to docs/api/webhooks.md.
    module Entities
      module_function

      def user(h)
        return nil if h.blank?

        pick(h, 'id', 'username', 'name', 'avatar_url', 'url')
      end

      def team(h)
        return nil if h.blank?

        pick(h, 'id', 'name', 'path', 'url')
      end

      def repository(h)
        return nil if h.blank?

        {
          'id'             => h['id'],
          'name'           => h['name'],
          'path'           => h['path'],
          'full_path'      => h['path_with_namespace'],
          'full_name'      => h['name_with_namespace'],
          'private'        => h['private'],
          'default_branch' => h['default_branch'],
          'description'    => h['description'],
          'url'            => h['url']
        }
      end

      def label(h)
        pick(h, 'id', 'name', 'color')
      end

      def ticket(h)
        pick(h, 'id', 'ident', 'title', 'body', 'state', 'state_name', 'type_name', 'url', 'created_at', 'updated_at').merge(
          'author'        => user(h['author']),
          'assignee'      => user(h['assignee']),
          'collaborators' => Array(h['collaborators']).filter_map { |u| user(u) },
          'labels'        => Array(h['labels']).map { |l| label(l) }
        )
      end

      def pull_request(h)
        pick(h, 'id', 'iid', 'title', 'body', 'state', 'source_branch', 'target_branch', 'merged', 'merge_status',
             'merge_commit_sha', 'url', 'created_at', 'updated_at', 'closed_at').merge(
          'author'    => user(h['author']),
          'reviewers' => Array(h['reviewers']).filter_map { |u| user(u) },
          'labels'    => Array(h['labels']).map { |l| label(l) }
        )
      end

      def comment(h)
        pick(h, 'id', 'body', 'commit_id', 'url', 'created_at', 'updated_at').merge(
          'author' => user(h['author']),
          'target' => {
            'type'      => h['target_type'],
            'id'        => h['target_id'],
            'iid'       => h['target_iid'],
            'ident'     => h['target_ident'],
            'title'     => h['target_title'],
            'type_name' => h['target_type_name']
          }
        )
      end

      # Commit authors are git identities, not accounts, so their email is kept
      def commit(h)
        return nil if h.blank?

        pick(h, 'id', 'message', 'timestamp', 'url').merge('author' => pick(h['author'].to_h, 'name', 'email'))
      end

      def push(h)
        pick(h, 'ref', 'before', 'after', 'created', 'deleted', 'total_count').merge(
          'commits'     => Array(h['commits']).filter_map { |c| commit(c) },
          'head_commit' => commit(h['head_commit'])
        )
      end

      def release(h)
        pick(h, 'id', 'tag', 'title', 'body', 'url', 'created_at')
      end

      def sprint(h)
        pick(h, 'id', 'title', 'status', 'start_date', 'end_date', 'started_at', 'completed_at', 'url')
      end

      # Every listed key is always present (null when missing) so the shape is stable
      def pick(h, *keys)
        keys.index_with { |k| h[k] }
      end
    end
  end
end
