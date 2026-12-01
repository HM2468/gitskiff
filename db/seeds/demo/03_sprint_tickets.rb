# Demo sprint plus one ticket per visible ticket type; Todo stays in backlog.
#
# Each ticket describes the feature it demonstrates. States, assignees and
# priorities are spread out so the board and the lists show some variety.
# Tickets are saved with skip_notify, so no ticket.created event goes out.

puts '==> Seeding demo sprint and tickets...'

team  = DemoSeed.team
ticket_data = Seeder::DemoTicketData.new(team)

sprint = team.sprints.find_by(title: 'Demo sprint')
if sprint
  DemoSeed.log 'skipped sprint (exists)'
else
  start_date = Date.current - 3
  sprint = team.sprints.create!(
    title:       'Demo sprint',
    status:      'active',
    start_date:,
    end_date:    start_date + 13,
    started_at:  start_date.beginning_of_day,
    # One paragraph, no manual line breaks — the show page preserves
    # whitespace (whitespace-pre-wrap), so stored newlines become hard wraps.
    description: 'A sprint is a time box for a set of tickets. Plan it from the backlog, ' \
                 'start it, follow progress on the board, then complete it: unfinished ' \
                 'tickets move to the next sprint or back to the backlog. A team can ' \
                 'run several sprints at the same time.'
  )
  DemoSeed.log 'created sprint'
end

if team.tickets.exists?
  DemoSeed.log 'skipped tickets (the team already has tickets)'
  return
end

types = team.ticket_types.where(is_system: true).index_by(&:type_name)

create_ticket = lambda do |type_name, title:, description:, phase:, priority: 0,
                           labels: [], parent: nil, fields: {}|
  type = types.fetch(type_name)
  ticket = team.tickets.new(
    ticket_type: type,
    title:,
    description: Seeder::DemoTicketDescriptions.expand(title:, introduction: description),
    state_id:    type.ticket_states.find_by!(phase:).id,
    priority_id: priority,
    **ticket_data.attributes(title:, phase:, sprint:),
    parent_id:   parent&.id.to_i,
    label_names: labels
  )
  ticket.save!
  ticket_data.seed_collaborators(ticket)

  fields.each do |field_key, value|
    field = type.ticket_fields.find_by!(field_key:)
    ticket.ticket_field_values.create!(field_id: field.id) { |fv| fv.typed_value = value }
  end
  ticket
end

feature = create_ticket.call(
  'feature',
  title:    'Ticket types, fields and sub-tickets',
  phase:    'progressing',
  priority: 3,
  labels:   %w[feature],
  fields:   { 'cf_story_point' => 5 },
  description: <<~MD
    Every ticket has a **type** — Issue, Bug, Feature, Vulnerability or Chore here.
    The type decides which fields the ticket has, its states and its
    priorities.

    - Team settings → Ticket types: rename types, change colors, add your own
      fields (text, number, date, user, select …).
    - This ticket shows two built-in fields: **Story points** (5) and an
      assignee.
    - Tickets nest: the Chore below is a **sub-ticket** of this one. Open the
      Chore to see the parent link, or add a sub-ticket here.
  MD
)

create_ticket.call(
  'bug',
  title:    'States, priorities and deadlines',
  phase:    'not_started',
  priority: 4,
  labels:   %w[bug],
  fields:   { 'cf_deadline' => LocalDay.day_range(sprint.end_date).end },
  description: <<~MD
    A ticket moves through **states**: Todo → In progress → Done (or
    Canceled). Each state belongs to a phase — open, in progress, closed —
    which decides whether the ticket counts as finished in the sprint.

    Try it: change this ticket's state to *In progress* and watch the sprint
    progress update. This bug also has the highest **priority** and a
    **deadline** on the last day of the sprint. Team settings → Ticket states
    and Ticket priorities hold the presets.
  MD
)

create_ticket.call(
  'issue',
  title:    'Mentions, references and labels',
  phase:    'progressing',
  priority: 2,
  labels:   %w[enhancement],
  fields:   { 'cf_story_point' => 2 },
  description: <<~MD
    Every ticket gets a short **ident**: a key that tells the type —
    `#{types['issue'].ident_key}` for this one, `#{types['feature'].ident_key}` for
    the feature above — and a number counted within the type, like
    `#{feature.ident}`.

    Try it in a comment below:

    - `@demo-dave` mentions Dave and notifies him.
    - `#{feature.ident}` links the feature ticket.

    **Labels** (here: *enhancement*) tag tickets across types; manage them
    in Team settings → Labels.
  MD
)

create_ticket.call(
  'vulnerability',
  title:    'Session cookie was sent over plain HTTP',
  phase:    'resolved',
  priority: 1,
  labels:   %w[bug],
  description: <<~MD
    A **vulnerability** ticket records a security problem: where it was found,
    how to reproduce it and what an attacker could gain. This one is fixed, so
    it is **Done** — closed tickets leave the open lists but stay searchable.

    The discussion happens in the comments below the description. Comments
    are Markdown and can mention people and link tickets. The people involved
    — author, assignee, collaborators, anyone mentioned — get the activity in
    their inbox, and by email depending on their notification settings.
  MD
)

create_ticket.call(
  'chore',
  title:    'Remove the demo data when you are ready',
  phase:    'not_started',
  parent:   feature,
  description: <<~MD
    All demo content lives in the **#{DemoSeed::TEAM_NAME}** team, and none of
    it is special — edit it into your own, or remove it:

    1. Delete these five tickets and the *#{sprint.title}*.
    2. Delete the documents in the knowledge base.
    3. Members: remove #{DemoSeed::USERS.keys.map { |u| "`#{u}`" }.join(', ')}.
       Their initial password is `#{User::INITIAL_PASSWORD}`, changed at the first sign-in;
       block or remove them on an instance others can reach.
  MD
)

DemoSeed.log "created #{team.tickets.count} tickets"
