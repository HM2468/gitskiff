# frozen_string_literal: true

module PullRequests
  class ConversationService
    include Gitskiff::Routes.url_helpers
    include PunditCan
    include Teams::Dashboard::NoteHelper, DiffJsonHelper, NotesHelper

    CACHE_VERSION = 6

    attr_reader :current_user, :view_context, :params

    def initialize(pull_request, params, current_user, controller)
      @pull_request, @params, @current_user = pull_request, params, current_user
      @repo = @pull_request.repo
      @view_context = controller.view_context if controller.present?
      @is_api_call = controller.blank?
      @notes = @pull_request.notes.includes(:author, :repo, :diff_position, reactions: :user).order('notes.id')
      exclude_ids = PullRequestReview.unsubmitted_note_ids(@pull_request, current_user)
      @notes = @notes.where.not(id: exclude_ids)  if exclude_ids.present?
      note_root_ids = @notes.select { |note| note.is_pull_request_review }.map { |note| note.parent_id? ? note.ancestor_ids.first : note.id }.uniq
      pr_reviews = PullRequestReview.all.where(note_root_id: note_root_ids).index_by(&:note_root_id)
      @notes.each { |note| note.pull_request_review = pr_reviews[note.id] if note.is_pull_request_review }
      @team = @repo&.team
    end

    def notes_count
      @notes.size
    end

    def list
      Rails.cache.fetch(cache_key) do
        root_notes = pr_root_notes(@notes)
        conversation_items = pr_diff_position_to_solve(@pull_request.diff_positions, root_notes)
        root_notes.reject! { |note| note[:diff_position_id].present? }
        return (conversation_items + root_notes).sort { |a, b| a[:created_at] <=> b[:created_at] } if @is_api_call

        pull_request_review_notes = root_notes.select { |note| note[:pull_request_review] }
        pull_request_review_notes.each do |prrn|
          prrn_descendants = pr_diff_position_to_solve(@pull_request.diff_positions, prrn[:descendants])
          prrn[:descendants].reject! { |note| note[:diff_position_id].present? }
          prrn[:descendants] = prrn[:descendants] + prrn_descendants
          sub_root_notes = prrn[:descendants].select do |des|
            (des[:item_kind] == 'note') ? des[:parent][:id] == prrn[:id] : des[:notes].first[:parent][:id] == prrn[:id]
          end
          remaining_notes = prrn[:descendants] - sub_root_notes
          sub_root_notes.each do |rn|
            if rn[:item_kind] == 'note'
              rn[:descendants] = remaining_notes.select { |note| note[:ancestor_ids][1] == rn[:id] }
            else
              rn[:pull_request_review] = prrn[:pull_request_review]
              rn[:pull_request_review_state] = prrn[:pull_request_review_state]
              temp_notes_arr = []
              rn[:notes].each do |rn_note|
                rn_note[:descendants] = rn[:notes].select { |note| note[:ancestor_ids][1] == rn_note[:id] }
                temp_notes_arr += rn_note[:descendants]
              end
              rn[:notes] = rn[:notes] - temp_notes_arr
            end
          end
          prrn[:notes] = sub_root_notes
        end
        root_notes.reject! { |note| note[:pull_request_review] }
        (conversation_items + root_notes + pull_request_review_notes).sort { |a, b| a[:created_at] <=> b[:created_at] }
      end
    end

    private

    def cache_key
      [
        "pr-conversations-list-#{CACHE_VERSION}",
        @current_user&.id,
        @pull_request.id,
        @notes.to_a.sort_by(&:updated_at).last&.updated_at.to_i,
        @pull_request.pull_request_reviews_with_cache.sort_by(&:updated_at).last&.updated_at.to_i,
        @pull_request.diff_positions.to_a.sort_by(&:updated_at).last&.updated_at.to_i,
        @notes.size,
        @notes.flat_map(&:reactions).max { |a, b| a.id <=> b.id }&.id.to_i,
        @pull_request.diff_refs.base_sha,
        @pull_request.diff_refs.head_sha,
        @repo&.public,
        @repo&.status,
        @is_api_call
      ].join
    end
  end
end
