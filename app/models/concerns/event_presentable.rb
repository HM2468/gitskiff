# frozen_string_literal: true

# EventPresentable centralises all human-readable / display logic for Event.
#
# Covers:
#   - action predicate methods  (push?, created?, starred?, …)
#   - action naming             (action_name, push_action_name)
#   - push detail helpers       (ref_name, branch_name, commits, …)
#   - target helpers            (ticket, note, pull_request, target_title, …)
#   - note helpers              (note_target, note_target_iid, …)
#   - validity / properness     (valid_action?, valid_target?, proper?)
#   - compound predicates       (created_repo?, joined_repo?, push_with_commits?, …)
module EventPresentable
  extend ActiveSupport::Concern

  # Action predicates

  %w[merged created closed reopened joined left kick_out be_left forked be_forked starred destroyed
     cleared changed_state followed transfer synced change_project_category].each do |act|
    define_method "#{act}?" do
      self.action == Event.const_get(act.upcase)
    end
  end

  def release?
    push? && data.is_a?(Hash) && data[:release]
  end

  def push?
    (action == Event::PUSHED || action == Event::TAG_PUSHED) && valid_push?
  end

  def force_push?
    !!event_data[:force_push]
  rescue
    false
  end

  def merged_push?
    options.is_a?(Hash) && 'merged_push' == options[:detail_action].to_s
  end

  def membership_changed?
    joined? || left? || kick_out? || be_left? || forked? || be_forked? || transfer?
  end

  def valid_action?
    push? || starred? || destroyed? || membership_changed? || followed?
  end

  def proper?(current_user = nil)
    return @proper unless @proper.nil?
    @proper = (valid_action? || valid_target?) && (!author.try(:blocked?) || current_user.try(:is_admin?))
  end

  # Action naming

  ACTION_NAME_MAP = {
    3  => 'closed',
    7  => 'merged',
    4  => 'reopened',
    8  => 'joined',
    9  => 'left',
    17 => 'kick_out',
    18 => 'be_left',
    6  => 'commented',
    11 => 'forked',
    12 => 'forked',
    22 => 'synced',
    21 => 'transfer',
    1  => 'created',
    13 => 'starred',
    14 => 'destroyed',
    15 => 'cleared',
    16 => 'changed_state',
    20 => 'followed',
    23 => 'change_project_category'
  }.freeze

  def action_name
    return 'commented' if note?
    ACTION_NAME_MAP.fetch(action, '')
  end

  def push_action_name
    if new_ref?
      'pushed new'
    elsif rm_ref?
      'deleted'
    else
      'pushed to'
    end
  end

  # Push detail helpers

  def ref_name
    @ref_name ||= tag? ? tag_name : branch_name
  end

  def branch_name
    @branch_name ||= Gitskiff::Git.branch_name(event_data[:ref])
  end

  def tag_name
    @tag_name ||= Gitskiff::Git.tag_name(event_data[:ref])
  end

  # Max 20 commits from push DESC
  def commits
    @commits ||= event_data[:commits].reverse rescue []
  end

  def commits_more_than_ten
    event_data[:commits_more_than_ten]
  end

  def commits_count
    event_data[:total_commits_count] || commits.count || 0
  end

  def commit_from
    event_data[:before]
  end

  def short_commit_from
    commit_from.to_s[0...7]
  end

  def commit_to
    event_data[:after]
  end

  def short_commit_to
    commit_to.to_s[0...7]
  end

  def valid_push?
    !!event_data[:ref]
  rescue
    false
  end

  def tag?
    event_data[:ref]['refs/tags']
  end

  def branch?
    event_data[:ref]['refs/heads']
  end

  def new_ref?
    commit_from.start_with?('00000')
  end

  def rm_ref?
    commit_to.start_with?('00000')
  end

  def md_ref?
    !(rm_ref? || new_ref?)
  end

  def batch_refs?
    event_data[:batch_refs].present?
  end

  def push_with_commits?
    md_ref? && commits && commits.any? && commit_from && commit_to
  end

  def last_push_to_non_root?
    branch? && repo && repo.default_branch != branch_name
  end

  # Target type predicates

  %w[repo note milestone ticket pull_request user project follow].each do |t|
    define_method "#{t}?" do
      self.target_type == t.camelcase
    end
  end

  def valid_target?
    (repo? || ticket? || pull_request? || note? || milestone? || user? || project? || follow?) && !!target
  end

  # Target accessors

  def ticket
    target if ticket?
  end

  def note
    target if note?
  end

  def pull_request
    target if pull_request?
  end

  def forked_repo
    return repo if forked?
    target if be_forked?
  end

  def be_forked_repo
    return repo.try(:parent) if forked?
    repo if be_forked?
  end

  def target_title
    if target.respond_to?(:title)
      target.title
    elsif target.respond_to?(:name)
      target.name
    else
      ''
    end
  end

  def target_iid
    return target.ident if target_type == 'Ticket' && target.present?
    target.respond_to?(:iid) ? target.iid : target_id
  end

  def target_pre_iid
    if target.blank? && target_type == 'Ticket'
      recycled = TicketRecycleBin.find_by_id(self.target_id)
      return "##{recycled&.ident}"
    end
    iid = target_iid
    return "!#{iid}" if target.is_a?(PullRequest)
    "##{iid}"
  end

  # Compound predicates

  def created_repo?
    created? && repo?
  end

  def joined_repo?
    joined? && repo
  end

  def left_repo?
    (left? || kick_out? || be_left?) && repo
  end

  def created_branch?
    push? && branch? && new_ref?
  end

  def created_tag?
    push? && tag? && new_ref?
  end

  def deleted_branch?
    push? && branch? && rm_ref?
  end

  def deleted_tag?
    push? && tag? && rm_ref?
  end

  # Note helpers

  %w[commit comment ticket pull_request].each do |t|
    define_method "note_#{t}?" do
      self.target.try(:noteable_type) == t.camelcase
    end
  end

  def note_target
    target.try(:noteable)
  end

  def note_commit_id
    target.commit_id
  end

  def note_short_commit_id
    note_commit_id[0, 7]
  end

  def note_target_id
    if note_commit?
      target.commit_id
    else
      target.noteable_id.to_s
    end
  end

  def note_target_iid
    target.respond_to?(:noteable_iid) ? target.noteable_iid : note_target_id
  end

  def note_target_pre_iid
    target.respond_to?(:noteabled_per_iid) ? target.noteabled_per_iid : ''
  end

  def note_target_title
    target.respond_to?(:noteable_title) ? target.noteable_title : ''
  end

  def wall_note?
    target.try(:noteable_type).blank?
  end

  # Identity

  def ident
    [ author_id, action_name, target_type, target_id ].join('_').freeze
  end
end
