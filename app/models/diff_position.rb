# frozen_string_literal: true

# == Schema Information
#
# Table name: diff_positions(Diff position info for PR review comments)
#
#  id               :integer          not null, primary key
#  base_sha         :string(40)       not null
#  diff_hunk        :text
#  head_sha         :string(40)       not null
#  line_code        :string           not null
#  new_line         :integer
#  new_path         :text             not null
#  old_line         :integer
#  old_path         :text             not null
#  original_backup  :text             not null
#  resolved_at      :datetime
#  resolved_state   :boolean          default(FALSE), not null
#  start_line_code  :string
#  start_new_line   :integer
#  start_old_line   :integer
#  start_sha        :string(40)       not null
#  created_at       :datetime
#  updated_at       :datetime
#  author_id        :integer          not null
#  pull_request_id  :integer          not null
#  resolved_user_id :integer
#
# Indexes
#
#  idx_diff_pos_author  (author_id)
#  idx_diff_pos_pr      (pull_request_id)
#

class DiffPosition < ActiveRecord::Base
  serialize :original_backup, coder: JSON, type: Hash

  belongs_to :author, class_name: 'User'
  belongs_to :resolved_user, class_name: 'User', foreign_key: 'resolved_user_id'
  belongs_to :pull_request, inverse_of: :diff_positions

  has_many :notes, dependent: :destroy, inverse_of: :diff_position
  has_many :comments, dependent: :destroy, inverse_of: :diff_position

  before_validation :set_default_diff_refs, on: :create
  before_validation :set_line_code_and_diff_hunk, on: :create, if: -> { repository&.exists? }
  before_validation -> { self.original_backup = attrs }, on: :create

  validates :author_id, presence: true
  validates :pull_request_id, presence: true
  validates :head_sha, presence: true
  validates :start_sha, presence: true
  validates :base_sha, presence: true
  validates :new_path, presence: true
  validates :old_path, presence: true
  validates :line_code, presence: true
  validates :start_line_code, presence: true, if: -> { start_new_line.present? || start_old_line.present? }

  after_commit :touch_pr_conversations_on_update, on: :update

  before_create :update_position, if: -> { errors.blank? && repository&.exists? }

  delegate :repo, to: :pull_request, allow_nil: true
  delegate :repository, to: :repo, allow_nil: true
  delegate :diff_refs, :start_line, :end_line, :paths, :diff_lines, :file_path, :line_range,
           :from_line_index, :to_line_index, :diff_file,
           to: :position, allow_nil: true
  delegate :diff_refs, :start_line, :end_line, :paths, :diff_lines, :file_path, :line_range,
           :from_line_index, :to_line_index, :diff_file,
           to: :original_position, allow_nil: true, prefix: :original

  default_scope { includes(pull_request: :repo) }

  def self.attrs
    [
      :head_sha, :start_sha, :base_sha,
      :new_path, :old_path,
      :start_new_line, :start_old_line, :start_line_code,
      :new_line, :old_line, :line_code
    ]
  end

  def attrs
    attributes.symbolize_keys!.slice(*self.class.attrs)
  end

  def outdated?
    diff_refs != pull_request.diff_refs
  end

  def position
    @position ||= Diff::Position.new(attrs.merge(repository:, diff_hunk:))
  end

  def original_position
    @original_position ||= Diff::Position.new(original_backup.symbolize_keys!.merge(repository:, diff_hunk:))
  end

  def update_position(diff_refs = self.pull_request.diff_refs)
    return unless self.position.complete?
    return unless diff_refs.complete?
    return if self.diff_refs == diff_refs

    new_position = if self.diff_refs.head_sha != diff_refs.head_sha || self.diff_refs.base_sha != diff_refs.base_sha
                     Diff::PositionTracer.new(
                       repo: self.repo,
                       old_diff_refs: self.diff_refs,
                       new_diff_refs: diff_refs,
                       paths: self.paths
                     ).trace(self.position)
                   else
                     position.diff_refs = diff_refs
                     position
                   end

    return unless new_position

    self.assign_attributes(new_position.to_h.slice(*self.class.attrs))
    @position = new_position
  end

  def diff_file_root_notes(current_user)
    normal_root_notes = normal_root_notes_with_cache || []
    review_root_notes = diff_file_review_root_notes(current_user)
    normal_root_notes + review_root_notes
  end

  def diff_file_normal_root_notes
    self.notes.where(ancestry: nil)
  end

  def normal_root_notes_with_cache
    Note.dp_normal_root_notes_with_cache(self)
  end

  def diff_file_review_root_notes(current_user)
    review_ids = self.pull_request.visible_review_ids(current_user)
    return [] if review_ids.empty?

    self.notes.where(pr_review_id: review_ids).to_a
  end

  def diff_file_root_comments(current_user)
    normal_root_comments_with_cache + diff_file_review_root_comments(current_user)
  end

  def diff_file_normal_root_comments
    self.comments.where(parent_id: nil)
  end

  def normal_root_comments_with_cache
    Comment.dp_normal_root_comments_with_cache(self) || []
  end

  def diff_file_review_root_comments(current_user)
    review_ids = self.pull_request.visible_review_ids(current_user)
    return [] if review_ids.empty?

    self.comments.where(pr_review_id: review_ids).to_a
  end

  def create_pr_conversation
    PrConversation.create(
      pull_request_id:,
      resource_object_id: id,
      resource_object_type: 'DiffPosition',
      public_state: 1,
      created_at:,
      updated_at:
    )
  end

  private def touch_pr_conversations_on_update
    touch_dp_conversation
    touch_review_conversations
  end

  private def touch_dp_conversation
    PrConversation.where(pull_request_id:, resource_object: self)
                  .each(&:reset_update_time)
  end

  private def touch_review_conversations
    review_ids = notes.where.not(pr_review_id: nil).distinct.pluck(:pr_review_id) +
                 comments.where.not(pr_review_id: nil).distinct.pluck(:pr_review_id)
    PrConversation.where(
      pull_request_id:,
      resource_object_id: review_ids.uniq,
      resource_object_type: 'PrReview'
    ).each(&:reset_update_time)
  end

  private def set_default_diff_refs
    self.base_sha ||= pull_request&.diff_refs&.base_sha
    self.head_sha ||= pull_request&.diff_refs&.head_sha
    self.start_sha ||= pull_request&.diff_refs&.start_sha
  end

  private def set_line_code_and_diff_hunk
    if start_new_line == new_line && start_old_line == old_line
      errors.add(base: 'The starting line and ending line of multi-line comments cannot be the same')
    else
      self.start_line_code = start_line.line_code
      self.line_code = end_line.line_code
      self.diff_hunk = diff_lines.map(&:text).join
    end
  end
end
