# frozen_string_literal: true

module Repos
  module PullRequests
    # Builds the conversation timeline for a pull request view.
    #
    # PrConversation is the single index of every timeline-worthy event on a
    # PR (comments, diff-position threads, and system operate logs); this
    # service reads that index, batch-loads the underlying resource for each
    # entry, and formats them into the shapes the view/API expect.
    #
    # Diff-position threads are always returned in full — they're capped by
    # how many lines a diff can have and the Files-changed tab needs the
    # complete set to mount each thread under its code row. Plain notes and
    # operate logs (which can grow unbounded on a long-lived PR) are paged:
    # #list returns only the most recent `limit`, and #earlier walks further
    # back via an id cursor.
    #
    # Usage:
    #   svc = Repos::PullRequests::ConversationService.new(pull_request, params, current_user, view_context)
    #   items, older_count, before_id = svc.list
    #   items, older_count, before_id = svc.earlier(before_id:, limit: 10) if before_id
    class ConversationService
      include Gitskiff::Routes.url_helpers
      include PunditCan
      include ActionView::Helpers::TranslationHelper
      include ActionView::Helpers::TagHelper
      include DiffJsonHelper, CommentsHelper, OperateLogs::PullRequestHelper, TicketRoutesHelper

      DEFAULT_LIMIT = 10

      attr_reader :current_user, :params, :view_context

      def initialize(pull_request, params, current_user, view_context)
        @pull_request = pull_request
        @params       = params
        @current_user = current_user
        @repo         = pull_request.repo
        @view_context = view_context
        @team         = @repo&.team

        @draft_review_comment_ids = PrReview.draft_comment_ids(pull_request, current_user)
      end

      # Diff-position threads (always in full) + the most recent `limit`
      # notes/operate logs. Returns [items, older_count, next_before_id] —
      # older_count is how many earlier notes/operate logs exist beyond what's
      # included, and next_before_id is the cursor #earlier needs to fetch the
      # page before this one (nil once there's nothing earlier). Tracked
      # separately from `items` because diff-position entries — interleaved
      # into the sorted result — carry no conversation_id, so the earliest
      # array entry isn't reliably a note/operate_log.
      def list(limit: DEFAULT_LIMIT)
        visible_scope = visible_conversations
        total = visible_scope.count
        recent = visible_scope.order(id: :desc).limit(limit).to_a.reverse

        items = format_conversations(recent) + diff_position_items
        [ items.sort_by { |i| i[:created_at] }, [ total - recent.size, 0 ].max, recent.first&.id ]
      end

      # The next page of earlier notes/operate logs, walking backwards from
      # before_id (exclusive). Returns [items, older_count, next_before_id] like #list.
      def earlier(before_id:, limit: DEFAULT_LIMIT)
        visible_scope = visible_conversations.where('id < ?', before_id)
        total = visible_scope.count
        page = visible_scope.order(id: :desc).limit(limit).to_a.reverse

        [ format_conversations(page).sort_by { |i| i[:created_at] }, [ total - page.size, 0 ].max, page.first&.id ]
      end

      # Timeline items for operate logs an action has just written (the sidebar
      # pickers' Turbo Stream reply appends them to the loaded list, newest
      # last, without reloading the page). Same shape as the #list entries.
      def operate_log_items(logs)
        logs.map { |log| as_operate_log_conversion(log) }
      end

      private

      # Notes, operate logs and submitted reviews. A review's summary is a
      # regular comment with its own conversation row; it is shown inside the
      # review entry, so that row is left out here (draft reviews too).
      def visible_conversations
        reviews = @pull_request.pr_reviews
        hidden = @pull_request.conversations
                              .where(resource_object_type: 'Comment', resource_object_id: reviews.where.not(root_comment_id: nil).select(:root_comment_id))
                              .or(@pull_request.conversations.where(resource_object_type: 'PrReview', resource_object_id: reviews.state_draft.select(:id)))
        @pull_request.conversations.where(resource_object_type: %w[Comment OperateLog PrReview]).where.not(id: hidden.select(:id))
      end

      def diff_position_items
        conversations = @pull_request.conversations.where(resource_object_type: 'DiffPosition').order(:id).to_a
        diff_positions_by_id = preload_diff_positions(conversations.map(&:resource_object_id))

        conversations.filter_map do |conversation|
          diff_position = diff_positions_by_id[conversation.resource_object_id]
          next if diff_position.nil?

          # Comments attached to a PrReview (pr_review_id present: pending
          # inline comments, not written yet) belong to their review, not to
          # the plain diff-position rendering.
          visible_comments = diff_position.comments.reject { |c| c.for_pr_review? || @draft_review_comment_ids.include?(c.id) }
          root_comments = pr_root_comments(visible_comments)
          next if root_comments.empty?

          as_to_solve_data(diff_position, root_comments)
        end
      end

      def format_conversations(conversations)
        return [] if conversations.blank?

        grouped_ids = conversations.map { |c| [ c.resource_object_id, c.resource_object_type ] }
                                    .group_by { |_id, type| type }
                                    .transform_values { |pairs| pairs.map(&:first) }

        comments_by_id     = preload_comments(grouped_ids['Comment'])
        operate_logs_by_id = preload_operate_logs(grouped_ids['OperateLog'])
        reviews_by_id      = preload_reviews(grouped_ids['PrReview'])
        summaries_by_id    = preload_comments(reviews_by_id.values.filter_map(&:root_comment_id))

        conversations.filter_map do |conversation|
          case conversation.resource_object_type
          when 'Comment'
            root, replies = comments_by_id[conversation.resource_object_id]
            next if root.nil? || @draft_review_comment_ids.include?(root.id)

            entry = as_pr_conversion_comment(root)
            entry[:descendants] = replies.reject { |c| @draft_review_comment_ids.include?(c.id) }
                                          .map { |c| as_pr_conversion_comment(c) }
            entry
          when 'OperateLog'
            log = operate_logs_by_id[conversation.resource_object_id]
            next if log.nil?

            as_operate_log_conversion(log)
          when 'PrReview'
            review = reviews_by_id[conversation.resource_object_id]
            next if review.nil?

            as_review_conversion(review, summaries_by_id[review.root_comment_id])
          end
        end
      end

      # PrConversation only indexes a top-level comment's root; replies never
      # get their own conversation row (see PrCommentConversable#handle_normal_comment_conversation),
      # so batch-load each root's descendants by root_id here — the same
      # trick as the old ConversationService's in-memory root_id match, just
      # scoped to the ids we actually need instead of every comment on the PR.
      def preload_comments(ids)
        return {} if ids.blank?

        includes = [ :author, :repo, :diff_position, :pr_review ]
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
                     .includes(comments: [ :author, :repo, :diff_position, :pr_review ])
                     .index_by(&:id)
      end

      def preload_reviews(ids)
        return {} if ids.blank?

        @pull_request.pr_reviews.where(id: ids).includes(:author, :dismissed_by).index_by(&:id)
      end

      # A review entry: who, which verdict, for which head, plus the summary
      # note (with its replies) when there is one. superseded: a later
      # verdict of the same author replaced it (computed, never stored).
      def as_review_conversion(review, summary)
        @latest_verdict_ids ||= PrReview.latest_verdict_ids(@pull_request.id)
        note = nil
        if summary
          root, replies = summary
          note = as_pr_conversion_comment(root)
          note[:descendants] = replies.map { |c| as_pr_conversion_comment(c) }
        end
        {
          item_kind: 'review',
          id: review.id,
          created_at: review.created_at.to_i,
          state: review.state,
          author: review.author,
          dismissed_by: review.dismissed_by,
          short_head_sha: review.short_head_sha,
          superseded: PrReview::VERDICT_STATES.include?(review.state) && !@latest_verdict_ids.include?(review.id),
          note:
        }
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
    end
  end
end
