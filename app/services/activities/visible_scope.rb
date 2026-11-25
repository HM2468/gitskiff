# frozen_string_literal: true

module Activities
  # SQL subqueries use current object permissions, never the event's historic
  # public flag. Missing and deleted objects fail closed. Neither viewer nor
  # profile owner can use their profile to bypass an object's access rules.
  #
  # author: the feed shows this user's actions only; nil keeps every author
  # team:   the feed shows this team's events only (the team activity stream)
  class VisibleScope
    ACTIONS = {
      'Repo' => [ Event::CREATED, Event::TRANSFER, Event::CLEARED, Event::DESTROYED ],
      'Ticket' => [ Event::CREATED, Event::CHANGED_STATE, Event::DESTROYED ],
      'PullRequest' => [ Event::CREATED, Event::CLOSED, Event::REOPENED, Event::MERGED ],
      'Comment' => [ Event::COMMENTED ],
      'WikiEntry' => [ Event::CREATED, Event::UPDATED, Event::DESTROYED ]
    }.freeze

    def initialize(viewer, author: nil, team: nil)
      @viewer, @author, @team = viewer, author, team
    end

    def resolve
      result = visible_to(@viewer)
      result = result.where(id: visible_to(@author).select(:id)) if @author && @viewer != @author
      result
    end

    private

    def visible_to(user)
      objects = ObjectScope.new(user)
      base = Event.where(origin: %w[user seed])
      base = base.where(author_id: @author.id) if @author
      base = base.where(team_id: @team.id) if @team
      branches = [ base.where(action: Event::TAG_OR_PUSHED, target_type: nil, repo_id: objects.repos(:repo).select(:id)) ]
      targets = {
        'Repo' => objects.repos(:repo), 'Ticket' => objects.tickets,
        'PullRequest' => objects.pull_requests, 'WikiEntry' => objects.wiki_entries,
        'Comment' => objects.comments
      }
      targets.each do |type, relation|
        branches << base.where(target_type: type, action: ACTIONS.fetch(type), target_id: relation.select(:id))
      end
      branches.reduce(&:or)
    end
  end
end
