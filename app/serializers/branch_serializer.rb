# frozen_string_literal: true

# A git branch with its head commit.
#
#   BranchSerializer.new(BranchSerializer::Row.from(git_branch, repo))
class BranchSerializer
  include Alba::Resource
  include SerializerHelpers

  # Repo-aware view of a GitObject::Branch
  Row = Data.define(:name, :commit, :state, :default, :protected, :repo) do
    def self.from(branch, repo)
      raw = branch.dereferenced_target
      new(name: branch.name, commit: raw && Commit.new(raw, repo), state: branch.state.to_s,
          default: branch.name == repo.default_branch, protected: repo.protected_branch?(branch.name), repo:)
    end
  end

  attributes :name, :state, :default, :protected
  attribute(:commit)   { |b| b.commit && CommitSerializer.new(b.commit, params:).to_h }
  attribute(:html_url) { |b| repo_html_url(b.repo, "/tree/#{b.name}") }
end
