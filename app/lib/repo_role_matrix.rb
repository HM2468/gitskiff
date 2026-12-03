# frozen_string_literal: true

# The permission matrix of the repository roles reference page
# (repo_settings/roles): the five repository roles as columns, highest
# first, against their permissions in groups. No access has no column — it
# is no role and allows nothing; the banner above the table says so. A row's
# cells are in column order, one of :yes, :no or a conditional value (:own,
# :reviewer, :up_to_maintainer, :any_level — the pill's tooltip explains
# it). The cells describe a private repository; the banner adds what a
# public one opens to every signed-in user. `groups(team_scoped)` swaps the
# tickets group — a team repository's tickets, bound to it or being linked
# to it — for the issues of a personal repository. Rules:
# docs/repo_permissions.md, "Repository roles" and "Repository gates".
module RepoRoleMatrix
  # RepoMember levels as [enum key, level], highest first, No access left out
  def self.columns
    RepoMember.access_levels.reject { |_, level| level == RepoMember::NO_ACCESS }.sort_by { |_, level| -level }
  end

  GROUPS = [
    { group: :code, icon: :code, rows: [
      { key: :read, cells: %i[yes yes yes yes yes] },
      { key: :push, cells: %i[yes yes yes yes no] }
    ] },
    # An author edits and closes their own pull request while they can read
    # the repository — a Viewer's, opened on a public repository, included
    { group: :pull_requests, icon: :pr, rows: [
      { key: :pull_request_open,    cells: %i[yes yes yes yes no] },
      { key: :pull_request_review,  cells: %i[reviewer reviewer reviewer reviewer no] },
      { key: :pull_request_merge,   cells: %i[yes yes yes yes no] },
      { key: :pull_request_edit,    cells: %i[yes yes yes own own] },
      { key: :pull_request_dismiss, cells: %i[yes yes own own no] }
    ] },
    # A comment's author deletes it at any level (CommentPolicy)
    { group: :comments, icon: :comment, rows: [
      { key: :comment,        cells: %i[yes yes yes yes yes] },
      { key: :comment_delete, cells: %i[yes yes yes own own] }
    ] },
    { group: :wiki, icon: :wiki, rows: [
      { key: :wiki_create, cells: %i[yes yes yes yes no] },
      { key: :wiki_edit,   cells: %i[yes yes yes own no] }
    ] },
    # The tickets of a team repository — the team tickets bound to it — follow
    # the levels like every other resource (RepoConcerns::Issue), and linking
    # or unlinking a ticket is Repo Maintainer's. Its author deletes a ticket
    # while they can read the repository. A personal repository shows
    # ISSUES_GROUP instead.
    { group: :tickets, icon: :ticket, rows: [
      { key: :ticket_read,   cells: %i[yes yes yes yes yes] },
      { key: :ticket_create, cells: %i[yes yes yes yes no] },
      { key: :ticket_edit,   cells: %i[yes yes yes yes no] },
      { key: :ticket_delete, cells: %i[yes yes yes own own] },
      { key: :ticket_unlink, cells: %i[yes yes yes no no] }
    ] },
    { group: :releases, icon: :release, rows: [
      { key: :release_create, cells: %i[yes yes yes yes no] },
      { key: :release_edit,   cells: %i[yes yes yes own no] }
    ] },
    { group: :settings, icon: :settings, rows: [
      { key: :settings_pages, cells: %i[yes yes no no no] },
      { key: :members,        cells: %i[any_level up_to_maintainer no no no] }
    ] },
    # The danger zone, in its page's order
    { group: :danger_zone, icon: :error_warning, rows: [
      { key: :visibility, cells: %i[yes yes no no no] },
      { key: :archive,    cells: %i[yes yes no no no] },
      { key: :transfer,   cells: %i[yes no no no no] },
      { key: :clear,      cells: %i[yes no no no no] },
      { key: :delete,     cells: %i[yes no no no no] }
    ] }
  ].freeze

  # The issues of a personal repository follow the levels like every other
  # resource (RepoConcerns::Issue): read with Repo Viewer, create and edit
  # with Repo Developer, delete with Repo Maintainer or as the author
  ISSUES_GROUP = {
    group: :issues, icon: :issue, rows: [
      { key: :issue_read,   cells: %i[yes yes yes yes yes] },
      { key: :issue_create, cells: %i[yes yes yes yes no] },
      { key: :issue_edit,   cells: %i[yes yes yes yes no] },
      { key: :issue_delete, cells: %i[yes yes yes own own] }
    ]
  }.freeze

  # The groups for one repository: a team repository lists its tickets, a
  # personal repository its issues (the same levels, nothing to link)
  def self.groups(team_scoped)
    team_scoped ? GROUPS : GROUPS.map { |group| group[:group] == :tickets ? ISSUES_GROUP : group }
  end
end
