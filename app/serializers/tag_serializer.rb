# frozen_string_literal: true

# A git tag with the commit it points to.
#
#   TagSerializer.new(TagSerializer::Row.from(git_tag, repo))
class TagSerializer
  include Alba::Resource
  include SerializerHelpers

  # Repo-aware view of a GitObject::Tag
  Row = Data.define(:name, :message, :commit, :repo) do
    def self.from(tag, repo)
      raw = tag.dereferenced_target
      new(name: tag.name, message: tag.message.presence, commit: raw && Commit.new(raw, repo), repo:)
    end
  end

  attributes :name, :message
  attribute(:commit)   { |t| t.commit && CommitSerializer.new(t.commit, params:).to_h }
  attribute(:html_url) { |t| repo_html_url(t.repo, "/tree/#{t.name}") }
end
