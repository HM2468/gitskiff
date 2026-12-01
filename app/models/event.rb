# == Schema Information
#
# Table name: events(Activity events)
#
#  id          :integer          not null, primary key
#  action      :integer
#  public      :boolean          default(TRUE)
#  target_type :string
#  title       :string
#  created_at  :datetime
#  updated_at  :datetime
#  author_id   :integer
#  repo_id     :integer          default(0)
#  target_id   :integer
#  team_id     :integer          default(0)
#
# Indexes
#
#  idx_events_author_created_public  (author_id,created_at,public)
#  idx_events_author_public_created  (author_id,public,created_at)
#  idx_events_created                (created_at)
#  idx_events_repo_created_action    (repo_id,created_at,action)
#  idx_events_repo_public            (repo_id,public)
#  idx_events_team_created           (team_id,created_at)
#  idx_events_tid_ttype              (target_id,target_type)
#

class Event < ActiveRecord::Base
  include NullableTeam
  include EventPresentable

  attr_accessor :data, :options

  CREATED       = 1
  UPDATED       = 2
  CLOSED        = 3
  REOPENED      = 4
  PUSHED        = 5
  COMMENTED     = 6
  MERGED        = 7
  JOINED        = 8  # User joined repo
  LEFT          = 9  # User left repo
  DESTROYED     = 14
  CLEARED       = 15
  CHANGED_STATE = 16
  KICK_OUT      = 17
  BE_LEFT       = 18
  TAG_PUSHED    = 19
  FOLLOWED      = 20
  TRANSFER      = 21
  SYNCED        = 22

  EVENT_ACTION_ARRAY = [ PUSHED, TAG_PUSHED, CREATED, UPDATED, CLOSED, REOPENED, COMMENTED, MERGED,
                        JOINED, LEFT, DESTROYED, CLEARED,
                        CHANGED_STATE, KICK_OUT, BE_LEFT, FOLLOWED, TRANSFER, SYNCED
                        ].freeze
  TAG_OR_PUSHED = [ PUSHED, TAG_PUSHED ].freeze

  COMMITS_LIMIT = 12

  delegate :name, :email, to: :author, prefix: true, allow_nil: true
  delegate :title, to: :ticket, prefix: true, allow_nil: true
  delegate :title, to: :pull_request, prefix: true, allow_nil: true
  belongs_to :author, class_name: 'User'
  belongs_to :repo
  belongs_to :target, polymorphic: true
  belongs_to :team
  has_one :event_data_obj, class_name: 'EventData', dependent: :destroy

  before_save :set_team_id_and_action
  after_create :fresh_team_last_event_date
  after_create :on_event_create
  after_commit :on_event_commit

  validates :author_id, presence: true
  validates :origin, inclusion: { in: %w[user seed system] }

  # Scopes

  scope :recent,           -> { order('created_at DESC') }
  scope :recent_id,        -> { order('id DESC') }
  scope :code_push,        -> { where(action: [ PUSHED, TAG_PUSHED ]) }
  scope :within_today,     -> { where('created_at >= ?', Time.current.beginning_of_day) }
  scope :contribution,     -> { where(action: [ CREATED, PUSHED, MERGED ]) }
  scope :with_author,      ->(author) { where(author_id: author).recent }
  scope :with_team_author, ->(author) { where(author_id: author) }
  scope :public_only,      -> { where(public: true) }
  scope :private_only,     -> { where(public: false) }
  scope :relate_ticket,    -> { where(target_type: %w[Ticket PullRequest]) }
  scope :relate_repo,      -> { where(target_type: [ 'Repo', nil ]) }
  scope :during_day,       ->(day) { where('created_at >= ?', Time.current - day.days) }
  scope :since,            ->(datetime) { where('"events".created_at >= ?', datetime) }
  scope :before_time,      ->(datetime) { where('created_at <= ?', datetime) }
  scope :by_comment_id,    ->(id) { where(target_type: 'Comment', target_id: id) }

  scope :with_team_repo_ids, ->(repo_ids) {
    where(repo_id: repo_ids)
  }

  # Class methods

  class << self
    def get_exclude_query_action(actions = [])
      EVENT_ACTION_ARRAY - actions
    end

    def determine_action(record)
      if %w[Ticket PullRequest].include?(record.class.name)
        Event::CREATED
      elsif record.kind_of?(Comment)
        Event::COMMENTED
      end
    end

    def update_ref_event_data(repo, ref, data = {})
      event_data = EventData.joins(:event).where(events: { repo_id: repo.id, action: TAG_PUSHED }).find do |e|
        e.data[:ref] == "refs/tags/#{ref.name}" && e.data[:after] == ref.commit.id
      end

      return if event_data.nil?
      event_data.instance_variable_set(:@readonly, false) if event_data.readonly?
      event_data.update_attribute(:data, event_data.data.merge(data)) if data.present?
    end

    def create_ref_event(repo, user, ref, action = 'add', prefix = 'refs/heads', ref_pr_id = nil, release: false)
      before, after = if action.to_s == 'add'
                        [ GitObject::BLANK_SHA, ref.commit.id ]
                      else
                        [ ref.commit.id, GitObject::BLANK_SHA ]
                      end

      Events::Factory.push(repo, user.id, {
        ref: prefix.present? ? "#{prefix}/#{ref.name}" : ref,
        before:,
        after:,
        release:
      }, {
        target_id: ref_pr_id,
        async_save: true
      })
    end

    def with_event(user_id, prev_id = nil, limit = 20)
      with_event_(user_id, prev_id, false, limit)
    end

    def received_events_with(user_id, prev_id = nil, limit = 20, show_all = false)
      with_event_(user_id, prev_id, true, limit, show_all)
    end

    def with_event_(user_id, prev_id = nil, received = false, limit = 20, show_all = false)
      user_id = user_id.to_i
      prev_id = prev_id.to_i
      limit   = limit.to_i

      prev_id_cond   = prev_id > 0 ? "events.id < #{prev_id}" : nil
      received_cond  = "\"events\".\"author_id\" <> #{user_id} #{'AND \"events\".\"public\" = 1' unless show_all}" if received

      ids = []

      unless received
        ids << where(author_id: user_id)
                 .where.not(action: SYNCED)
                 .where(prev_id_cond)
                 .order('events.id DESC')
                 .limit(limit)
                 .pluck(:id)
      end


      where(id: ids.flatten.uniq.sort { |a, b| b <=> a }.first(limit)).order('id desc')
    end

    def with_repos(p_ids, prev_id = nil, limit = 20, show_all = false, options = {})
      return [] if p_ids.blank?
      p_ids = Array(p_ids).map(&:to_i)

      events = where(repo_id: p_ids)
      events = events.where("events.id < #{prev_id.to_i}") if prev_id.to_i > 0
      events = events.where(public: true) unless show_all

      user_ids        = Array.wrap(options[:user_ids] || options['user_ids']).presence
      exclude_actions = Array.wrap(options[:exclude_actions] || options['exclude_actions']).presence

      events = events.where(author_id: user_ids)         if user_ids
      events = events.where.not(action: exclude_actions) if exclude_actions

      ids = events.order('events.created_at desc').limit(limit.to_i).pluck(:id)
      where(id: ids).order('events.id desc')
    end

    def with_user(user, prev_id = nil, limit = 20, show_all = false, end_time = nil)
      limit   = limit.to_i
      user    = user.is_a?(User) ? user : User.find_by(id: user.to_i)
      user_id = user&.id
      return [] if user_id.nil?

      events = where(author_id: user_id)
                 .where.not(action: SYNCED)
                 .where('events.created_at >= ?', user.created_at.utc)
      events = events.where(public: true) unless show_all
      events = events.where("events.id < #{prev_id.to_i}") if prev_id.to_i > 0

      if end_time
        end_time = end_time.is_a?(Time) ? end_time : Time.zone.parse(end_time.to_s) rescue nil
        events = events.where('events.created_at <= ?', end_time.utc) if end_time
      end

      ids = events.order('events.id desc').limit(limit).pluck(:id)
      where(id: ids).order('events.id desc')
    end

    def with_report(team, user, start_created_at, end_created_at, prev_id = nil, limit = 20)
      limit = [ limit.to_i, 1 ].max rescue 20
      team  = team.is_a?(Team) ? team : Team.find_by(id: team.to_i)
      user  = user.is_a?(User) ? user : User.find_by(id: user.to_i)
      return [] if team.blank? || user.blank?

      parse_time = ->(v) {
        case v
        when Time    then v
        when Integer then Time.zone.at(v)
        when Date    then v.to_time
        else              Time.zone.parse(v.to_s)
        end
      }

      start_date = parse_time.(start_created_at) rescue Time.current.beginning_of_week
      end_date   = parse_time.(end_created_at)   rescue Time.current.end_of_week

      events = team.events
                   .where(action: TAG_OR_PUSHED, author_id: user.id)
                   .where('created_at >= ? AND created_at <= ?', start_date, end_date)
                   .order('created_at desc')
                   .limit(limit)

      events = events.where("events.id < #{prev_id.to_i}") if prev_id.to_i > 0
      events
    end

    def with_team(team, prev_id = nil, limit = 20, options = {})
      limit   = [ limit.to_i, 1 ].max rescue 20
      team    = team.is_a?(Team) ? team : Team.find_by(id: team.to_i)
      return [] if team.blank?

      options      = options.with_indifferent_access rescue {}
      prev_id      = prev_id.to_i
      prev_id_cond = prev_id > 0 ? "events.id < #{prev_id}" : nil

      events = team.events

      if options[:start_created_at].present?
        start_time = (Time.zone.at(options[:start_created_at]) rescue Time.current)
        events = events.since(start_time)
      end
      if options[:end_created_at].present?
        end_time_val = (Time.zone.at(options[:end_created_at]) rescue Time.current)
        events = events.before_time(end_time_val)
      end

      check_array = ->(opt) { opt.is_a?(Array) && opt.present? }

      already_limit = false

      events = case options[:scope]
               when 'repo'
                 events.with_team_repo_ids(options[:repo_ids] || []).relate_repo
               when 'ticket'
                 events.with_team_repo_ids(options[:repo_ids] || []).relate_ticket
               when 'my'
                 events.with_team_author(options[:user_ids])
               else
                 events.with_team_repo_ids(options[:repo_ids] || [])
               end

      events = events.where.not(action: SYNCED) if options[:scope] != 'repo'

      if check_array.(options[:user_ids]) && options[:show_all]
        events = events.with_team_author(options[:user_ids])
      end

      events = events.where(prev_id_cond).limit(limit) unless already_limit
      events.recent
    end

    # Preloads +associations+ on the events; ticket targets always get what
    # the feed reads from them — the type with its fields (ident and title
    # are computed from them), the field values, the state and the team —
    # plus whatever +options[:ticket]+ names.
    def preload_data(events, associations, options = {})
      ActiveRecord::Associations::Preloader.new(records: events, associations:).call

      tickets = events.select(&:ticket?).filter_map(&:target)
      if tickets.present?
        ticket_associations = Array(options[:ticket]) | [ { ticket_type: :ticket_fields }, :ticket_field_values, :ticket_state, :team ]
        ActiveRecord::Associations::Preloader.new(records: tickets, associations: ticket_associations).call
      end

      events
    end
  end

  # Event data

  def event_data
    return { ref: "refs/heads/#{repo&.default_branch || 'master'}", before: '', after: '' } if data.nil? || data.is_a?(String)
    data
  end

  def data
    @data || event_data_obj.try(:data)
  rescue ArgumentError => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__} #{self.id}: #{e}."
    nil
  end

  # Other

  def in_repo?
    repo_id.to_i > 0 && repo
  end

  def expire_cache
    return unless author
    users = [ author ]
    users << target if user?

    keys = I18n.available_locales.flat_map do |l|
      users.flat_map do |u|
        [
          "views/user-community-sidebar-#{u.username}-#{l}",
          "views/user-community-sidebar-#{u.username}-#{l}-public"
        ]
      end
    end

    Rails.cache.delete_multi(Array(keys)) if keys.any?
  end

  def fresh_team_last_event_date
    return if team_id == 0
    team = Team.find_by(id: team_id)
    return unless team
    return if team.last_event_date && team.last_event_date >= created_at
    team.update_column(:last_event_date, created_at)
  end


  private

  def set_team_id_and_action
    if team_id.nil?
      eid = repo.try(:team_id)
      eid ||= target.team_id if target.respond_to?(:team_id)
      self.team_id = eid
    end
    self.action = Event::TAG_PUSHED if action == Event::PUSHED && tag?
  end

  def on_event_create
    if repo.present? && action != Event::COMMENTED
      attrs = {}
      attrs[:last_activity_at] = created_at if repo.last_activity_at.nil? || repo.last_activity_at < created_at
      attrs[:last_push_at] = created_at if push? && (repo.last_push_at.nil? || repo.last_push_at < created_at)
      repo.update(attrs) if attrs.any?
    end

    expire_cache
    update_last_push_event if push?
    persist_push_notification if options&.[](:push_receipt)
  end

  def on_event_commit
    return if options&.[](:push_receipt)
    persist_push_notification
  end

  def persist_push_notification
    if data.present?
      ev_data = EventData.find_or_create_by(event_id: id)
      ev_data.update_attribute(:data, data) unless ev_data.data == data
      self.event_data_obj = ev_data
    end

    return if options&.[](:silent)

    if transaction_include_any_action?([ :create ])
      if push? && !bulk_push?
        event_key = tag? ? 'repo.push_tag' : 'repo.push_code'
        EventBus.publish(event_key, actor: author, subject: self, team: repo&.team,
          metadata: { suppress_push_hooks: !!options&.[](:suppress_hooks), skip_ci: !!options&.[](:skip_ci) })
      end
    end
  end

  def update_last_push_event
    author.cache_recent_push(id) if show_last_push_widget? && !already_has_pull_request?
  end

  def already_has_pull_request?
    return false if repo.blank?
    PullRequest.where(
      repo_id: repo.id,
      source_branch: ref_name,
      state: [ 'opened', 'merged' ]
    ).where(
      'state = ? OR (state = ? AND closed_at > ?)',
      'opened', 'merged', created_at
    ).exists?
  end

  def show_last_push_widget?
    !merged_push? && last_push_to_non_root? && !rm_ref? && repo &&
      repo.pr_enabled
  end
end
