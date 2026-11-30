# frozen_string_literal: true

# Pull request summary, shared by the Web list, /user/pull_requests and the
# repo pulls API. The `detail` trait adds the description, merge state, branch
# SHAs, reviewers, labels and linked tickets; callers should preload pr_info,
# labels, pr_reviewers: :user, merged_log: :user and related_tickets with
# repo: :namespace, ticket_state and team.
class PullRequestSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :iid, :created_at, :updated_at
  attribute(:title)       { |o| o.title }
  attribute(:state)       { |o| o.state }
  attribute(:is_opened)   { |o| o.opened? }
  attribute(:is_merged)   { |o| o.merged? }
  attribute(:is_closed)   { |o| o.closed? }
  attribute(:is_draft)    { |o| o.draft? }
  attribute(:is_review)   { |o| o.review? }
  attribute(:can_merge)   { |o| o.can_merge?(include_draft: true) }
  attribute(:conflicted)  { |o| o.opened? && !o.can_be_merged? && !o.auto_create_pending? }
  attribute(:comment_count) { |o| o.comment_count }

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
    source_name = "#{o.repo&.namespace&.display_name rescue nil}:#{o.source_branch}"
    { name: source_name }
  end

  attribute :target_branch do |o|
    { name: "#{o.repo.namespace.display_name}:#{o.target_branch}" }
  end

  trait :detail do
    attribute(:body)            { |o| o.body }
    attribute(:merge_status)    { |o| o.merge_status }
    attribute(:mergeable) do |o|
      if o.can_be_merged? then true
      elsif o.cannot_be_merged? then false
      end
    end
    attribute(:review_required) { |o| !o.check_state_check_off? }
    attribute(:review_approved) { |o| o.check_state_check_approved? }
    attribute(:head)            { |o| { ref: o.source_branch, sha: o.head_sha } }
    attribute(:base)            { |o| { ref: o.target_branch, sha: o.diff_refs&.base_sha } }
    attribute(:merge_commit_sha) { |o| o.merged? ? o.merge_commit_sha.presence : nil }
    attribute(:merged_at)       { |o| o.merged? ? o.merged_log&.created_at : nil }
    attribute(:merged_by)       { |o| o.merged? ? UserSerializer.represent(o.merged_log&.user) : nil }
    attribute(:closed_at)       { |o| o.closed_at }
    attribute(:commits_count)   { |o| o.commits_count }
    attribute(:additions)       { |o| o.pr_info&.additions }
    attribute(:deletions)       { |o| o.pr_info&.deletions }
    attribute(:labels) do |o|
      o.labels.map { |l| { id: l.id, name: l.name, color: l.color, description: l.description } }
    end
    attribute(:reviewers) { |o| ReviewerSerializer.new(o.pr_reviewers.to_a, params: { verdicts: o.review_verdicts }).to_h }
    # Linked tickets the viewer may read (PullRequest#readable_related_tickets);
    # preload related_tickets with repo: :namespace, ticket_state and team
    attribute(:tickets) do |o|
      o.readable_related_tickets(params[:current_user]).map do |ticket|
        {
          id:       ticket.id,
          ident:    ticket.ident,
          title:    ticket.title,
          phase:    ticket.phase,
          html_url: ticket_html_url(ticket)
        }
      end
    end
    attribute(:html_url)  { |o| repo_html_url(o.repo, "/pull/#{o.iid}") }
  end
end
