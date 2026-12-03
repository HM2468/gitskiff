# frozen_string_literal: true

# The permission matrix of the repository roles reference page
# (repo_settings/roles): the six repository roles as columns, highest first —
# Repo Denier closes the table with a dash in every row — against their
# permissions in groups. A row's cells are in column order, one of :yes, :no
# or a conditional value (:own, :reviewer, :up_to_maintainer, :any_level —
# the legend under the matrix explains them); `note:` names the conditions
# shown under the label. `groups(team_scoped)` swaps the tickets group — a
# team repository's tickets, bound to it or being linked to it — for the
# issues of a personal repository. Rules: docs/repo_permissions.md,
# "Repository roles" and "Repository gates".
module RepoRoleMatrix
  # RepoMember levels as [enum key, level], highest first, Repo Denier last
  def self.columns
    RepoMember.access_levels.sort_by { |_, level| -level }
  end

  GROUPS = [
    { group: :browse, rows: [
      { key: :read, cells: %i[yes yes yes yes yes no], note: :read }
    ] },
    { group: :code, rows: [
      { key: :push, cells: %i[yes yes yes yes no no], note: :push }
    ] },
    { group: :pull_requests, rows: [
      { key: :pull_request_open,    cells: %i[yes yes yes yes no no],     note: :pull_request_open },
      { key: :pull_request_review,  cells: %i[reviewer reviewer reviewer reviewer no no] },
      { key: :pull_request_merge,   cells: %i[yes yes yes yes no no],     note: :pull_request_merge },
      { key: :pull_request_edit,    cells: %i[yes yes yes own no no] },
      { key: :pull_request_dismiss, cells: %i[yes yes own own no no] }
    ] },
    { group: :comments, rows: [
      { key: :comment,        cells: %i[yes yes yes yes yes no] },
      { key: :comment_delete, cells: %i[yes yes yes own no no] }
    ] },
    { group: :wiki, rows: [
      { key: :wiki_create, cells: %i[yes yes yes yes no no] },
      { key: :wiki_edit,   cells: %i[yes yes yes own no no] }
    ] },
    # The tickets of a team repository — the team tickets bound to it — follow
    # the levels like every other resource (RepoConcerns::Issue), and linking
    # or unlinking a ticket is Repo Maintainer's like deleting it. A personal
    # repository shows ISSUES_GROUP instead.
    { group: :tickets, rows: [
      { key: :ticket_read,   cells: %i[yes yes yes yes yes no], note: :ticket_read },
      { key: :ticket_create, cells: %i[yes yes yes yes no no] },
      { key: :ticket_edit,   cells: %i[yes yes yes yes no no] },
      { key: :ticket_delete, cells: %i[yes yes yes own no no] },
      { key: :ticket_unlink, cells: %i[yes yes yes no no no] }
    ] },
    { group: :releases, rows: [
      { key: :release_create, cells: %i[yes yes yes yes no no] },
      { key: :release_edit,   cells: %i[yes yes yes own no no] }
    ] },
    { group: :settings, rows: [
      { key: :settings_pages, cells: %i[yes yes no no no no] },
      { key: :members,        cells: %i[any_level up_to_maintainer no no no no] }
    ] },
    # The danger zone, in its page's order
    { group: :danger_zone, rows: [
      { key: :visibility, cells: %i[yes yes no no no no] },
      { key: :archive,    cells: %i[yes yes no no no no] },
      { key: :transfer,   cells: %i[yes no no no no no] },
      { key: :clear,      cells: %i[yes no no no no no] },
      { key: :delete,     cells: %i[yes no no no no no] }
    ] }
  ].freeze

  # The issues of a personal repository follow the levels like every other
  # resource (RepoConcerns::Issue): read with Repo Viewer, create and edit
  # with Repo Developer, delete with Repo Maintainer or as the author
  ISSUES_GROUP = {
    group: :issues, rows: [
      { key: :issue_read,   cells: %i[yes yes yes yes yes no], note: :issue_read },
      { key: :issue_create, cells: %i[yes yes yes yes no no] },
      { key: :issue_edit,   cells: %i[yes yes yes yes no no] },
      { key: :issue_delete, cells: %i[yes yes yes own no no] }
    ]
  }.freeze

  # The groups for one repository: a team repository lists its tickets, a
  # personal repository its issues (the same levels, nothing to link)
  def self.groups(team_scoped)
    team_scoped ? GROUPS : GROUPS.map { |group| group[:group] == :tickets ? ISSUES_GROUP : group }
  end
end
