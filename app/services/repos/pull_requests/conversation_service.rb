# frozen_string_literal: true

module Repos
  module PullRequests
    # Builds the nested conversation timeline for a pull request view.
    #
    # Groups notes, operate logs, reviews, and diff-position items into a
    # chronologically sorted list. Result is cached by note/review/position
    # content hashes so the view renders fast on repeat requests.
    #
    # Usage:
    #   svc  = Repos::PullRequests::ConversationService.new(pull_request, params, current_user, controller)
    #   list = svc.list
    class ConversationService
      include Gitskiff::Routes.url_helpers
      include PunditCan
      include Teams::Dashboard::NoteHelper, DiffJsonHelper, NotesHelper

      CACHE_VERSION = 6

      attr_reader :current_user, :params

      def initialize(pull_request, params, current_user, controller)
        @pull_request = pull_request
        @params       = params
        @current_user = current_user
        @repo         = pull_request.repo
        @is_api_call  = controller.blank?
        @view_context = controller&.view_context

        @notes = pull_request.notes
                             .includes(:author, :repo, :diff_position, reactions: :user)
                             .order('notes.id')

        excluded = PullRequestReview.unsubmitted_note_ids(pull_request, current_user)
        @notes = @notes.where.not(id: excluded) if excluded.present?

        # Pre-attach review objects to avoid N+1 in downstream helpers.
        root_ids = @notes.select { |n| n.is_pull_request_review }
                         .map { |n| n.parent_id? ? n.ancestor_ids.first : n.id }
                         .uniq
        reviews  = PullRequestReview.where(note_root_id: root_ids).index_by(&:note_root_id)
        @notes.each { |n| n.pull_request_review = reviews[n.id] if n.is_pull_request_review }

        @team = @repo&.team
      end

      def notes_count = @notes.size

      def list
        Rails.cache.fetch(cache_key) { build_list }
      end

      private

      def build_list
        root_notes = pr_root_notes(@notes)
        conv_items = pr_diff_position_to_solve(@pull_request.diff_positions, root_notes)
        root_notes.reject! { |n| n[:diff_position_id].present? }

        return (conv_items + root_notes).sort_by { |i| i[:created_at] } if @is_api_call

        group_review_notes(root_notes, conv_items)
      end

      def group_review_notes(root_notes, conv_items)
        review_notes = root_notes.select { |n| n[:pull_request_review] }

        review_notes.each do |rn|
          sub_items = pr_diff_position_to_solve(@pull_request.diff_positions, rn[:descendants])
          rn[:descendants].reject! { |n| n[:diff_position_id].present? }
          rn[:descendants] = rn[:descendants] + sub_items

          sub_roots = rn[:descendants].select do |des|
            des[:item_kind] == 'note' ? des[:parent][:id] == rn[:id] : des[:notes].first[:parent][:id] == rn[:id]
          end
          remaining = rn[:descendants] - sub_roots

          sub_roots.each do |sr|
            if sr[:item_kind] == 'note'
              sr[:descendants] = remaining.select { |n| n[:ancestor_ids][1] == sr[:id] }
            else
              sr[:pull_request_review]       = rn[:pull_request_review]
              sr[:pull_request_review_state] = rn[:pull_request_review_state]
              tmp = []
              sr[:notes].each do |note|
                note[:descendants] = sr[:notes].select { |n| n[:ancestor_ids][1] == note[:id] }
                tmp += note[:descendants]
              end
              sr[:notes] -= tmp
            end
          end
          rn[:notes] = sub_roots
        end

        root_notes.reject! { |n| n[:pull_request_review] }
        (conv_items + root_notes + review_notes).sort_by { |i| i[:created_at] }
      end

      def cache_key
        [
          "pr-conversations-list-#{CACHE_VERSION}",
          @current_user&.id,
          @pull_request.id,
          @notes.to_a.max_by(&:updated_at)&.updated_at.to_i,
          @pull_request.pull_request_reviews_with_cache.max_by(&:updated_at)&.updated_at.to_i,
          @pull_request.diff_positions.to_a.max_by(&:updated_at)&.updated_at.to_i,
          @notes.size,
          @notes.flat_map(&:reactions).max_by(&:id)&.id.to_i,
          @pull_request.diff_refs.base_sha,
          @pull_request.diff_refs.head_sha,
          @repo&.public,
          @repo&.status,
          @is_api_call
        ].join('-')
      end
    end
  end
end
