# frozen_string_literal: true

class PullRequestSerializer
  include Alba::Resource

  attributes :id, :iid, :created_at, :updated_at
  attribute(:title)       { |o| o.title }
  attribute(:state)       { |o| o.state }
  attribute(:is_opened)   { |o| o.is_opened? }
  attribute(:is_merged)   { |o| o.merged? }
  attribute(:is_closed)   { |o| o.closed? }
  attribute(:is_draft)    { |o| o.draft? }
  attribute(:is_review)   { |o| o.review? }
  attribute(:can_merge)   { |o| o.can_merge?(include_draft: true) }
  attribute(:conflicted)  { |o| o.is_opened? && !o.can_be_merged? && !o.exists_auto_pr_key? }
  attribute(:notes_count) { |o| o.notes_count }

  attribute :author do |o|
    author = o.author
    next nil unless author

    {
      id: author.id,
      username: author.username,
      name: author.name,
      avatar_url: author.avatar_url,
      href: "/#{author.username}"
    }
  end

  attribute :repo do |o|
    repo = o.repo
    next nil unless repo

    {
      id: repo.id,
      name: repo.name,
      path: repo.path_with_namespace,
      full_path: "/#{repo.path_with_namespace}"
    }
  end

  attribute :source_branch do |o|
    source_name = if o.lightweight?
                    o.source_branch
                  else
                    "#{o.source&.namespace&.human_name rescue nil}:#{o.source_branch}"
                  end
    { name: source_name }
  end

  attribute :target_branch do |o|
    { name: "#{o.repo.namespace.human_name}:#{o.target_branch}" }
  end
end
