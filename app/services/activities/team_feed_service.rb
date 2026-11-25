# frozen_string_literal: true

module Activities
  # The team activity stream (team home): the events of one team the viewer
  # may read, narrowed to one kind of activity. Paged like the profile
  # activity feed: one batch per call, the cursor is the id of the last
  # event of the batch before it. Returns the batch, whether a next batch
  # exists and the next cursor; the controller serializes it for
  # events/list.
  class TeamFeedService < Service::TeamBase
    KINDS = %w[all push pull_request ticket knowledge_base].freeze
    # The record a kind is about; a comment on it counts towards that kind
    KIND_TARGETS = { 'pull_request' => 'PullRequest', 'ticket' => 'Ticket', 'knowledge_base' => 'WikiEntry' }.freeze

    def call
      kind   = KINDS.include?(params[:kind]) ? params[:kind] : 'all'
      size   = clamp_per_page(params[:per_page], default: PAGE_SIZE_MD)
      scope  = VisibleScope.new(current_user, team:).resolve
      batch  = kind_scope(scope, kind).recent_id
      batch  = batch.where('events.id < ?', params[:prev_id].to_i) if params[:prev_id].present?
      # One row more than the batch size tells whether a next batch exists
      rows     = batch.limit(size + 1).to_a
      events   = rows.first(size)
      success(payload: {
        kind:,
        kind_counts: KINDS.index_with { |value| kind_scope(scope, value).count },
        events:,
        has_more: rows.count > size,
        prev_id: events.last&.id
      })
    end

    private

    def kind_scope(scope, kind)
      return scope if kind == 'all'
      return scope.where(action: Event::TAG_OR_PUSHED, target_type: nil) if kind == 'push'

      target_type = KIND_TARGETS.fetch(kind)
      comments = Comment.where(target_type:).select(:id)
      scope.where(target_type:).or(scope.where(target_type: 'Comment', target_id: comments))
    end
  end
end
