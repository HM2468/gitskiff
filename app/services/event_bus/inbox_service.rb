# frozen_string_literal: true

# Reads and updates one user's in-app inbox (notify_deliveries, channel = database).
#
#   filter  - 'all' | 'mentions' | 'participating'
#   unread  - only unread threads
#   repo    - repo id, or 'none' for threads without a repo
class EventBus::InboxService
  FILTERS = %w[all mentions participating].freeze
  NO_REPO = 'none'
  BADGE_CAP = 99

  attr_reader :user, :filter, :repo

  def self.unread_count(user)
    NotifyDelivery.database_inbox(user).inbox_unread.limit(BADGE_CAP + 1).count
  end

  def initialize(user, filter: nil, unread: false, repo: nil)
    @user   = user
    @filter = FILTERS.include?(filter.to_s) ? filter.to_s : 'all'
    @unread = ActiveModel::Type::Boolean.new.cast(unread) || false
    @repo   = repo.presence&.to_s
  end

  def unread? = @unread

  # Unread first, then most recent activity (delivered_at is bumped on merge)
  def list
    scoped.includes(:notify_event).order(inbox_read: :asc, delivered_at: :desc, id: :desc)
  end

  def find(id)
    base.find(id)
  end

  # Marks the given rows, or every unread row matching the current filters
  def mark_read!(ids: nil)
    rel = ids.present? ? base.where(id: Array(ids)) : scoped
    rel.inbox_unread.update_all(inbox_read: true)
  end

  # Muted threads stop receiving new events (see Dispatcher::Channels::Database)
  def mute!(id, muted)
    row = find(id)
    row.update!(inbox_muted: muted, inbox_read: row.inbox_read || muted)
    row
  end

  # Unread counts for the flyout menu tabs
  def filter_counts
    unread = base.inbox_unread
    {
      'all'           => unread.count,
      'mentions'      => unread.inbox_mentions.count,
      'participating' => unread.inbox_direct_only.count
    }
  end

  # [[repo or nil, unread count], ...] ordered by count, nil = no repo
  def repo_counts
    counts = base.inbox_unread.group(:repo_id).count
    repos  = Repo.where(id: counts.keys.compact).index_by(&:id)
    counts
      .sort_by { |repo_id, count| [ -count, repo_id.to_i ] }
      .filter_map { |repo_id, count| [ repos[repo_id], count ] if repo_id.nil? || repos[repo_id] }
  end

  private

  def base
    NotifyDelivery.database_inbox(user)
  end

  def scoped
    rel = base
    rel = rel.inbox_mentions    if filter == 'mentions'
    rel = rel.inbox_direct_only if filter == 'participating'
    rel = rel.inbox_unread      if unread?
    rel = rel.where(repo_id: repo == NO_REPO ? nil : repo.to_i) if repo
    rel
  end
end
