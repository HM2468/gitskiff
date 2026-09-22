# frozen_string_literal: true

module Repos
  module PullRequests
    # Builds the nested conversation timeline for a pull request view.
    #
    # PrConversation is the single index of every timeline-worthy event on a
    # PR (comments, diff-position threads, and system operate logs); this
    # service reads that index, batch-loads the underlying resource for each
    # entry, and formats them into the shapes the view/API already expect.
    # Result is cached by content hashes so the view renders fast on repeat
    # requests.
    #
    # Usage:
    #   svc  = Repos::PullRequests::ConversationService.new(pull_request, params, current_user, controller)
    #   list = svc.list
    class ConversationService
      include Gitskiff::Routes.url_helpers
      include PunditCan
      include ActionView::Helpers::TranslationHelper
      include ActionView::Helpers::TagHelper
      include DashboardCommentHelper, DiffJsonHelper, CommentsHelper, OperateLogs::PullRequestHelper

      CACHE_VERSION = 3

      attr_reader :current_user, :params, :view_context

      def initialize(pull_request, params, current_user, controller)
        @pull_request = pull_request
        @params       = params
        @current_user = current_user
        @repo         = pull_request.repo
        @is_api_call  = controller.blank?
        @view_context = controller&.view_context
        @team         = @repo&.team

        @draft_review_comment_ids = PrReview.draft_comment_ids(pull_request, current_user)
      end

      def list
        Rails.cache.fetch(cache_key) { build_list }
      end

      private

      def build_list
        conversations = @pull_request.conversations.order(:id).to_a
        grouped_ids   = conversations.map { |c| [ c.resource_object_id, c.resource_object_type ] }
                                      .group_by { |_id, type| type }
                                      .transform_values { |pairs| pairs.map(&:first) }

        comments_by_id       = preload_comments(grouped_ids['Comment'])
        diff_positions_by_id = preload_diff_positions(grouped_ids['DiffPosition'])
        operate_logs_by_id   = preload_operate_logs(grouped_ids['OperateLog'])

        items = conversations.filter_map do |conversation|
          case conversation.resource_object_type
          when 'Comment'
            root, replies = comments_by_id[conversation.resource_object_id]
            next if root.nil? || @draft_review_comment_ids.include?(root.id)

            entry = as_pr_conversion_comment(root)
            entry[:descendants] = replies.reject { |c| @draft_review_comment_ids.include?(c.id) }
                                          .map { |c| as_pr_conversion_comment(c) }
            entry
          when 'DiffPosition'
            diff_position = diff_positions_by_id[conversation.resource_object_id]
            next if diff_position.nil?

            # Comments attached to a PrReview (pr_review_id present) belong to
            # the 'PrReview' conversation entry, which is skipped above —
            # exclude them here so a shared diff_position thread doesn't leak
            # review-only comments into the plain diff-position rendering.
            visible_comments = diff_position.comments.reject { |c| c.for_pr_review? || @draft_review_comment_ids.include?(c.id) }
            root_comments = pr_root_comments(visible_comments)
            next if root_comments.empty?

            as_to_solve_data(diff_position, root_comments)
          when 'OperateLog'
            log = operate_logs_by_id[conversation.resource_object_id]
            next if log.nil?

            as_operate_log_conversion(log)
          else
            # 'PrReview' has no production write path (see PullRequests::ReviewsController#submit) —
            # skip rather than render a half-built GitHub-style pending-review entry.
            next
          end
        end

        items.sort_by { |i| i[:created_at] }
      end

      # PrConversation only indexes a top-level comment's root; replies never
      # get their own conversation row (see PrCommentConversable#handle_normal_comment_conversation),
      # so batch-load each root's descendants by root_id here — the same
      # trick as the old ConversationService's in-memory root_id match, just
      # scoped to the ids we actually need instead of every comment on the PR.
      def preload_comments(ids)
        return {} if ids.blank?

        includes = [ :author, :repo, :diff_position, :pr_review, { reactions: :user } ]
        roots = @pull_request.comments.where(id: ids).includes(*includes).index_by(&:id)
        replies = Comment.where(target: @pull_request, root_id: ids).includes(*includes).group_by(&:root_id)

        ids.each_with_object({}) do |id, result|
          root = roots[id]
          next if root.nil?

          result[id] = [ root, replies[id] || [] ]
        end
      end

      def preload_diff_positions(ids)
        return {} if ids.blank?

        @pull_request.diff_positions.where(id: ids)
                     .includes(comments: [ :author, :repo, :diff_position, :pr_review, { reactions: :user } ])
                     .index_by(&:id)
      end

      def preload_operate_logs(ids)
        return {} if ids.blank?

        @pull_request.operate_logs.where(id: ids).includes(:user).index_by(&:id)
      end

      def as_operate_log_conversion(log)
        {
          item_kind: 'operate_log',
          id: log.id,
          created_at: log.created_at.to_i,
          icon: pr_operate_log_icon_helper(log),
          html: pr_operate_log_helper(log, team: @team)
        }
      end

      # OperateLogs::PullRequestHelper#pr_operate_log_helper expects link_to_url
      # (see PullRequestsHelper#link_to_url) — this service isn't rendered
      # from a view, so there's no ActionView::Helpers::UrlHelper to fall
      # back to; go straight through view_context, same as basic_comment_template's markup_s calls.
      def link_to_url(*args, &block)
        view_context.link_to(*args, &block)
      end

      def cache_key
        [
          "pr-conversation-list-#{CACHE_VERSION}",
          I18n.locale,
          @current_user&.id,
          @pull_request.id,
          @pull_request.conversations.maximum(:updated_at).to_i,
          @pull_request.diff_refs.base_sha,
          @pull_request.diff_refs.head_sha,
          @repo&.visibility,
          @repo&.archived?,
          @is_api_call
        ].join('-')
      end
    end
  end
end
