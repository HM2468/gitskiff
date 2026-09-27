# frozen_string_literal: true

# A wiki page at a given commit (Repos::Wikis::ReadService#version result)
class WikiVersionSerializer
  include Alba::Resource

  Version = Data.define(:page, :sha, :content, :commit)

  attributes :sha, :content
  one :page,   resource: WikiPageSerializer
  one :commit, resource: CommitSerializer
end
