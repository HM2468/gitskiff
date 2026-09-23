# encoding: utf-8

class EventBus::InboxService
  attr_accessor :current_user, :options
  class NoSqlUpdateBlock < StandardError; end

  def initialize(current_user, options = {})
    @current_user = current_user
    @options = options
  end

  def get_notices
    get_notice_list.inbox_unread_and_recent
  end

  def get_notifications
    deliveries = NotifyDelivery.database_inbox(current_user)
    deliveries = filter_by_ids(deliveries, options[:ids])
    deliveries = filter_by_ids(deliveries, options[:notification_ids])
    deliveries = filter_by_repo_id(deliveries, options[:repo_id])
    deliveries = filter_unread(deliveries, options[:unread])
    deliveries = filter_direct(deliveries, options[:participating])
    deliveries = filter_by_mention(deliveries, options[:type])
    deliveries = filter_by_since(deliveries, options[:since])
    deliveries = filter_by_before(deliveries, options[:before])
    deliveries
  end

  def mark_mute(mute)
    return unless options[:target_type].present? && options[:target_id].present?

    NotifyDelivery
      .database_inbox(current_user)
      .joins(:notify_event)
      .where(notify_events: {
        subject_type: options[:target_type].camelize,
        subject_id:   options[:target_id]
      })
      .update_all(inbox_muted: mute)
  end

  def mark_notices
    if options[:noti_ids].present?
      ids = case options[:noti_ids].class.name
            when 'Array'  then options[:noti_ids].map(&:to_i)
            when 'String' then options[:noti_ids].split(/,/).map(&:to_i)
            else [ options[:noti_ids].to_i ]
            end
      NotifyDelivery.database_inbox(current_user).inbox_unread.where(id: ids).update_all(inbox_read: true)
    elsif options[:target_type].present? && options[:target_id].present?
      NotifyDelivery
        .database_inbox(current_user)
        .inbox_unread
        .joins(:notify_event)
        .where(notify_events: {
          subject_type: options[:target_type].camelize,
          subject_id:   options[:target_id]
        })
        .update_all(inbox_read: true)
    elsif options[:scope].present?
      mark_scope_notices
    end
  end

  def get_total_unread_count
    base = NotifyDelivery.database_inbox(current_user).inbox_unread

    info_count    = base.inbox_events.limit(100).count
    referer_count = base.inbox_mentions.limit(100).count

    {
      total:   info_count + referer_count,
      infos:   info_count,
      referer: referer_count
    }
  end

  def get_namespaced_unread_count
    unread = NotifyDelivery.database_inbox(current_user).inbox_unread

    result = {}
    unread.where('repo_id > 0').group(:repo_id).count.each do |repo_id, count|
      repo = Repo.find_by(id: repo_id)
      scope = "repo_#{repo_id}"
      result[scope] = {
        scope:,
        count:,
        name: repo&.name_with_namespace
      }
    end

    other_count = unread.where(repo_id: nil).count
    if other_count > 0
      result[:other] = { scope: :other, count: other_count, name: 'Others' }
    end
    result
  end

  def get_namespace_total_notices
    base = get_notice_list
    if options[:repo_ids].present?
      base = base.where.not(repo_id: options[:repo_ids].split(',').map(&:to_i))
    end

    per_page = PageSizes.clamp_per_page(options[:per], default: PageSizes::PAGE_SIZE_MD)
    # Fetch one extra row beyond per_page to detect whether more rows exist.
    rows = base
      .select('repo_id, COUNT(*) as count')
      .group(:repo_id)
      .order('count DESC')
      .page(1).per(per_page + 1)

    has_more = rows.count > per_page
    results = rows.first(per_page).map do |obj|
      {
        scope: obj.repo_id,
        count: obj.count,
        name:  obj.repo_id.to_i > 0 ? Repo.find_by(id: obj.repo_id)&.name_with_namespace : 'Others'
      }
    end
    { list: results, has_more: }
  end

  def scope_namespace
    base = get_notice_list.inbox_unread_and_recent
    options[:namespace] != 'all' ? filter_by_scope_namespace(options[:namespace], base) : base
  end

  def get_notice_list
    base = NotifyDelivery.database_inbox(current_user)

    notices = case options[:scope] || 'referer'
              when 'infos'   then base.inbox_events
              when 'referer' then base.inbox_mentions
              else filter_by_scope_namespace(options[:scope], base)
              end

    case options[:tab] || 'unread'
    when 'unread'       then notices.inbox_unread
    when 'participant'  then notices.inbox_direct_only
    else notices
    end
  end

  def es_mark_notices(query: {}, update: { read: 1 }, &sql_update)
    raise NoSqlUpdateBlock unless block_given?
    sql_update.call
  end

  def mark_scope_notices
    case options[:scope]
    when 'infos'
      loop_mark_notices(NotifyDelivery.database_inbox(current_user).inbox_events.inbox_unread)
    when 'referer'
      loop_mark_notices(NotifyDelivery.database_inbox(current_user).inbox_mentions.inbox_unread)
    when 'all'
      loop_mark_notices(NotifyDelivery.database_inbox(current_user).inbox_unread)
    else
      loop_mark_notices(filter_by_scope_namespace(options[:scope], NotifyDelivery.database_inbox(current_user)).inbox_unread)
    end
  end

  protected

  def loop_mark_notices(unread_deliveries)
    total = unread_deliveries.count
    finished = 0

    while finished < total
      updated = unread_deliveries.limit(500).update_all(inbox_read: true)
      break if updated.zero?
      finished += updated
    end
    finished
  end

  def filter_by_repo_id(deliveries, _repo_id)
    if options[:repo_id].present?
      repo = Repo.find_by(id: options[:repo_id])
      repo.present? ? deliveries.where(repo_id: repo.id) : deliveries
    else
      deliveries
    end
  end

  def filter_by_before(deliveries, end_time)
    return deliveries unless end_time.present?
    t = end_time.is_a?(Time) ? end_time : (Time.parse(end_time.to_s) rescue Time.now.end_of_day)
    deliveries.where('updated_at <= ?', t)
  end

  def filter_by_since(deliveries, start_time)
    return deliveries unless start_time.present?
    t = start_time.is_a?(Time) ? start_time : (Time.parse(start_time.to_s) rescue Time.now)
    deliveries.where('updated_at >= ?', t)
  end

  def filter_unread(deliveries, unread)
    unread.present? ? deliveries.inbox_unread : deliveries
  end

  def filter_direct(deliveries, participating)
    participating.present? ? deliveries.inbox_direct_only : deliveries
  end

  def filter_by_mention(deliveries, type)
    case type
    when 'event'   then deliveries.inbox_events
    when 'referer' then deliveries.inbox_mentions
    else deliveries
    end
  end

  def filter_by_ids(deliveries, ids)
    ids = ids.split(/,/) if ids.is_a?(String)
    ids.present? ? deliveries.where(id: ids) : deliveries
  end

  def filter_by_scope_namespace(target, deliveries)
    type, id = target.to_s.split('_')
    if type == 'repo'
      deliveries.where(repo_id: id)
    elsif type == 'other'
      deliveries.where(repo_id: nil)
    else
      NotifyDelivery.none
    end
  end
end
