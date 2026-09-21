# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module PullRequestEntity
        extend self
        include Base

        def build(pr)
          return nil unless pr
          {
            type:             'PullRequest',
            id:               pr.id,
            iid:              pr.iid,
            title:            pr.title,
            body:             pr.body,
            state:            pr.state,
            source_branch:    pr.source_branch,
            target_branch:    pr.target_branch,
            author:           UserEntity.build(pr.author),
            reviewers:        pr.reviewer_users.map { |u| UserEntity.build(u, team: pr.team) },
            labels:           pr.label_pull_request_refs.includes(:label).map { |ref| LabelEntity.build(ref.label) },
            repo:             RepoEntity.build(pr.repo),
            url:              pr_url(pr),
            merge_commit_sha: pr.merge_commit_sha,
            merged:           pr.merged?,
            merge_status:     pr.merge_status,
            created_at:       pr.created_at&.iso8601,
            updated_at:       pr.updated_at&.iso8601,
            closed_at:        pr.closed_at&.iso8601
          }
        end

        private

        def pr_url(pr)
          repo_pull_request_url(pr.repo, pr)
        rescue
          nil
        end
      end
    end
  end
end
