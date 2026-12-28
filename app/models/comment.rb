# frozen_string_literal: true

# == Schema Information
#
# Table name: comments(Comments (target of the Note -> Comment rename))
#
#  id                                                              :integer          not null, primary key
#  body                                                            :text
#  level                                                           :integer          default(0)
#  mention_notified_user_ids(Users already notified as @mentioned) :bigint(8)        default([]), not null, is an Array
#  target_type                                                     :string
#  created_at                                                      :datetime         not null
#  updated_at                                                      :datetime         not null
#  author_id                                                       :integer
#  commit_id                                                       :string
#  diff_position_id                                                :integer
#  parent_id                                                       :bigint(8)
#  pr_review_id                                                    :bigint(8)
#  repo_id                                                         :integer          default(0)
#  root_id                                                         :bigint(8)
#  target_id                                                       :bigint(8)
#  updated_by_id                                                   :integer
#
# Indexes
#
#  idx_comments_commit_id         (commit_id)
#  idx_comments_diff_position_id  (diff_position_id)
#  idx_comments_parent_id         (parent_id)
#  idx_comments_pr_review_id      (pr_review_id)
#  idx_comments_repo_type         (repo_id,target_type)
#  idx_comments_root_id           (root_id)
#  idx_comments_target_type       (target_type)
#  idx_comments_target_updated    (target_id,target_type,updated_at)
#

class Comment < ActiveRecord::Base
  include Gitskiff::Routes.url_helpers
  include PrCommentConversable

  # NOTE: no enum here — target_type backs the polymorphic :target association,
  # and an enum accessor would return the key ("pull_request") instead of the
  # class name ("PullRequest"), breaking constantize.
  def for_ticket?       = target_type == 'Ticket'
  def for_pull_request? = target_type == 'PullRequest'
  def for_commit?       = target_type == 'Commit'
  def for_kb_entry?     = target_type == 'KbEntry'

  attr_accessor :updated_through_object, :preload_descendants, :activity_origin

  belongs_to :repo, class_name: 'Repo', foreign_key: 'repo_id', optional: true
  belongs_to :target, polymorphic: true
  belongs_to :author, class_name: 'User'
  belongs_to :updated_by, class_name: 'User', optional: true
  belongs_to :diff_position, inverse_of: :comments, optional: true
  belongs_to :pr_review, optional: true
  belongs_to :parent, class_name: 'Comment', optional: true

  has_many :children, class_name: 'Comment', foreign_key: :parent_id, dependent: :destroy
  has_one  :pr_conversation, as: :resource_object

  accepts_nested_attributes_for :diff_position,
                                allow_destroy: false,
                                update_only:   true,
                                reject_if:     :skip_create_diff_position?

  delegate :name, to: :repo, prefix: true
  delegate :name, :email, to: :author, prefix: true

  alias_method :pull_request, :target
  alias_method :ticket, :target

  after_create  :on_comment_after_create
  after_update  :on_comment_after_update
  after_destroy :on_comment_after_destroy
  after_commit  :on_comment_commit
  after_commit  :clear_pr_review, on: :destroy

  validates :author_id, presence: true
  validates :target_id, presence: true
  validate  :body_bytesize
  MAX_BODY = 64.kilobytes - 1

  scope :fresh,  -> { order('"comments".created_at ASC, "comments".id ASC') }
  scope :recent, -> { order('"comments".created_at DESC') }
  scope :inc_author_repo, -> { includes(:repo, :author) }

  def root?
    parent_id.nil?
  end

  def root_comment_id
    root_id || id
  end

  # Only 1 level of replies is supported (replies always point at the root),
  # so the ancestor chain is either empty (root) or just the root itself.
  def ancestor_ids
    root? ? [] : [ root_comment_id ]
  end

  def for_pr_review?
    pr_review_id.present?
  end

  def for_pr_normal_comment?
    diff_position_id.blank? && !for_pr_review?
  end

  def self.create_commit_reference_comment(subject, author, commit_id, message, repo_id = nil)
    repo = repo_id.present? ? Repo.find_by_id(repo_id) : subject.repo
    return if repo.blank?

    short_sha = commit_id[0, 7]
    commit_url = "#{repo.path_with_namespace}/commit/#{short_sha}"
    body = "#{message} \n-----From commit <a href=\"#{commit_url}\">#{short_sha}</a>"
    return if exists?(repo_id: repo.id, target_type: subject.class.name, target_id: subject.id, body:)

    create(
      body:,
      activity_origin: 'system',
      target_type: subject.class.name,
      target_id: subject.id,
      author:,
      repo:
    )
  end

  def votable?
    for_ticket? || for_pull_request?
  end

  def anchor
    "comment_#{id}"
  end

  def is_private?
    repo&.team_internal?
  end

  # Key of the rendered body in the Rails cache (Markdown::Renderer's cache_key
  # option). The rendering depends on who reads it — @mentions show team
  # members their remark, ticket references link for team members only
  # (Markdown::References) — so the viewer is part of the key.
  def markdown_cache_key(viewer)
    [ cache_key, viewer&.id ]
  end

  def discussion_id
    @discussion_id ||= [ :discussion, target_type.try(:underscore), target_id || commit_id ].join('-').to_sym
  end

  # Users this comment @mentions that may be notified: valid usernames outside
  # code and quotes (Mentions::Parser), able to read the target. PR, ticket
  # and KB discussions notify; PR review comments are never parsed.
  def notifiable_mention_ids
    return [] unless (for_pull_request? || for_ticket? || for_kb_entry?) && !for_pr_review?

    Mentions::Eligibility.users(Mentions::Parser.usernames(body), target).map(&:id)
  end

  def diff_position_attributes=(attributes)
    attributes[:pull_request_id] = target_id
    attributes[:author_id]       = author_id
    attributes = attributes.with_indifferent_access.slice(:pull_request_id, :author_id, *DiffPosition.attrs)
    super
  end

  private

  def skip_create_diff_position?
    persisted?
  end

  def on_comment_after_create
    comment_counter_cache
    link_referenced_tickets if for_ticket?
    activity_create_event_for_comment
  end

  # "ISSUE-12" references in a repo issue's description link the two tickets
  # both ways; the issue itself and unknown references are skipped
  def link_referenced_tickets
    ticket_idents = body.scan(Gitskiff::Regex::TICKET_IDENT_REFERENCE)
    ticket_idents.delete(target.ident)
    return unless repo.present?

    linked_tickets = repo.can_link_issues(author).where_idents(ticket_idents.uniq)
    linked_tickets.each { |t| t.two_way_link_to_ticket(target, author) }
  end

  def activity_create_event_for_comment
    return if target_type.blank?
    return if for_pr_review?
    Events::Factory.create_activity(self, Event.determine_action(self), author_id, nil, origin: activity_origin)
  end

  def on_comment_after_update
    return unless saved_change_to_body?

    event = Event.by_comment_id(id).first
    event.try(:expire_cache)
  end

  def on_comment_after_destroy
    comment_encounter_cache
  end

  def on_comment_commit
    if transaction_include_any_action?([ :create ])
      publish_created
    elsif transaction_include_any_action?([ :update ])
      publish_updated if saved_change_to_body?
    else
      EventBus.publish('repo.comment', actor: author, subject: self, team:) unless for_kb_entry? || destroyed_by_association.present?
    end

    target.try(:touch) if for_pull_request?
  end

  # The mentioned users are frozen in the event (its resolver never rereads
  # the body) and recorded as notified, so an edit only notifies new ones
  def publish_created
    mentioned = notifiable_mention_ids
    key = for_kb_entry? ? 'kb.comment_created' : 'comment.created'
    EventBus.publish(key, actor: author, subject: self, team:, metadata: { mentioned_user_ids: mentioned })
    update_column(:mention_notified_user_ids, mentioned) if mentioned.any?
    EventBus.publish('repo.comment', actor: author, subject: self, team:) unless for_kb_entry?
  end

  # An edit notifies the users it newly mentions — never one notified before
  # (re-saving, repeating or removing and re-adding a mention stays silent) —
  # as the editor. The notified set only grows.
  def publish_updated
    added = notifiable_mention_ids - mention_notified_user_ids
    if added.any?
      key = for_kb_entry? ? 'kb.comment_mentions_added' : 'comment.mentions_added'
      EventBus.publish(key, actor: updated_by || author, subject: self, team:,
                                                 metadata: { mentioned_user_ids: added })
      update_column(:mention_notified_user_ids, mention_notified_user_ids | added)
    end
    EventBus.publish('repo.comment', actor: author, subject: self, team:) unless for_kb_entry?
  end

  def comment_counter_cache
    return unless for_ticket? || for_pull_request?

    t = target&.reload
    return if t.blank? || for_pr_review?

    t.update_attribute(:comment_count, t.comment_count + 1)
  end

  def comment_encounter_cache
    return unless for_ticket? || for_pull_request?

    t = target&.reload
    return if t.blank?
    return if for_pr_review? && pr_review.nil?

    t.update_attribute(:comment_count, t.comment_count - 1)
  end

  def body_bytesize
    errors.add(:body, :too_long, count: MAX_BODY) if body.try(:bytesize).to_i > MAX_BODY
  end

  def team
    @team ||= repo.try(:team)
    @team ||= target.team if target.respond_to?(:team)
    @team
  end

  # Deleting the summary takes the review with it; every review is a submitted
  # one, so its inline comments never live on as a pending draft
  def clear_pr_review
    pr_review&.destroy if for_pr_review? && root?
  end
end
