# frozen_string_literal: true

# Git commit (Commit wrapper around a Gitaly commit).
class CommitSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :short_id, :title
  attribute(:message)        { |c| c.safe_message }
  attribute(:authored_date)  { |c| c.authored_date }
  attribute(:committed_date) { |c| c.committed_date }
  attribute(:parent_ids)     { |c| c.parent_ids }

  attribute :author do |c|
    user = commit_user(c.author_email)
    {
      name:       c.author_name,
      email:      c.author_email,
      username:   user&.username,
      avatar_url: user&.avatar_url
    }
  end

  attribute :committer do |c|
    { name: c.committer_name, email: c.committer_email }
  end

  attribute(:html_url) { |c| c.repo && repo_html_url(c.repo, "/commit/#{c.id}") }

  # Symbol-keyed hash (without parent_ids / committer / html_url) kept for the
  # Web services that embed a commit into their payload
  def self.hash_for(commit)
    return nil unless commit

    new(commit).to_h.deep_symbolize_keys.except(:parent_ids, :committer, :html_url)
  end

  private

  # Memoized per serializer instance so a commit list resolves each author once
  def commit_user(email)
    @commit_users ||= {}
    @commit_users.fetch(email) { @commit_users[email] = User.find_by_email(email) }
  end
end
