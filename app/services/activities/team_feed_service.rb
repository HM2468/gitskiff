# frozen_string_literal: true

module Activities
  # The team activity stream (team home): the events of one team the viewer
  # may read, narrowed to one kind of activity. Returns the paginated
  # relation; the controller serializes it for events/list.
  class TeamFeedService < Service::TeamBase
    include Pageable

    KINDS = %w[all push pull_request ticket knowledge_base].freeze
    # The record a kind is about; a comment on it counts towards that kind
    KIND_TARGETS = { 'pull_request' => 'PullRequest', 'ticket' => 'Ticket', 'knowledge_base' => 'WikiEntry' }.freeze

    def call
      kind   = KINDS.include?(params[:kind]) ? params[:kind] : 'all'
      scope  = VisibleScope.new(current_user, team:).resolve
      success(payload: {
        kind:,
        kind_counts: KINDS.index_with { |value| kind_scope(scope, value).count },
        events: kind_scope(scope, kind).order(created_at: :desc, id: :desc).page(page).per(per_page)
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
