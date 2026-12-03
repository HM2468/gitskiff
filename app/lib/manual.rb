# frozen_string_literal: true

# The user manual (/:username/home/manual/:doc, the Manual tile of the
# personal namespace rail): reference pages in groups, which the mid bar
# lists as the table of contents. A page is the partial manual/_<key>; the
# first page is the manual's landing page.
module Manual
  GROUPS = [
    { group: :permissions, pages: [
      { key: :repo_roles, icon: :setting_roles }
    ] }
  ].freeze

  def self.pages = GROUPS.flat_map { |group| group[:pages] }

  # Lookup for untrusted input (route params): no symbol creation
  def self.find(key) = pages.find { |page| page[:key].to_s == key.to_s }

  def self.default = pages.first
end
