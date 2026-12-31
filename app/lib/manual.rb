# frozen_string_literal: true

# The user manual (/manual/:doc, the Manual tile of the
# personal namespace rail): reference pages in groups, which the flyout menu
# lists as the table of contents; the first page is the landing page.
#
# A page is an article by default: its whole text — title, intro, sections
# of blocks — lives under manuals.<key> in config/locales/manuals.*.yml and
# manual/_article renders it (block types: ARTICLE_BLOCKS). A page that
# needs its own markup (the roles matrix) sets `partial: true` and is
# rendered from manual/_<key>.
module Manual
  GROUPS = [
    { group: :permissions, pages: [
      { key: :repo_roles,        icon: :setting_roles, partial: true },
      { key: :team_roles,        icon: :teams },
      { key: :branch_protection, icon: :lock }
    ] },
    { group: :code, pages: [
      { key: :pull_request_reviews, icon: :pr },
      { key: :bulk_pushes,          icon: :repo_commits }
    ] },
    { group: :tickets, pages: [
      { key: :tickets,       icon: :ticket },
      { key: :ticket_states, icon: :setting_states },
      { key: :ticket_types,  icon: :setting_types },
      { key: :sprints,       icon: :calendar }
    ] },
    { group: :integrations, pages: [
      { key: :cicd,     icon: :cicd },
      { key: :webhooks, icon: :webhook }
    ] }
  ].freeze

  # The block types of an article section, one key per block:
  #   p     - a paragraph (inline <code> <strong> <em> <a href> <br>)
  #   ul    - a bullet list of such strings
  #   table - { head: [...], rows: [[...], ...] }, cells like a paragraph
  #   code  - preformatted text, with an optional `label` (default text)
  #   note  - a paragraph in an info banner
  ARTICLE_BLOCKS = %i[p ul table code note].freeze

  def self.pages = GROUPS.flat_map { |group| group[:pages] }

  # Lookup for untrusted input (route params): no symbol creation
  def self.find(key) = pages.find { |page| page[:key].to_s == key.to_s }

  def self.default = pages.first
end
