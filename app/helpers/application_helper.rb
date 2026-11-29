# coding: utf-8

require 'digest/md5'
require 'uri'

module ApplicationHelper
  include UserHelper
  include UiComponentsHelper

  def feed_i18n_hash
    {
      # flatpickr tokens, so JS feed widgets format dates exactly like l(date)
      date_format:     t('date.formats.flatpickr'),
      just_now:        t('home.dashboard.feed.time.just_now'),
      minutes_ago:     t('home.dashboard.feed.time.minutes_ago'),
      hours_ago:       t('home.dashboard.feed.time.hours_ago'),
      days_ago:        t('home.dashboard.feed.time.days_ago'),
      and_more_events: t('home.dashboard.feed.and_more_events'),
      expand:          t('home.dashboard.feed.expand'),
      collapse:        t('home.dashboard.feed.collapse'),
      delete:          t('home.dashboard.feed.push.delete'),
      force_push:      t('home.dashboard.feed.push.force_push'),
      pushed_to:       t('home.dashboard.feed.push.pushed_to'),
      total_commits:   t('home.dashboard.feed.push.total_commits'),
      review:          t('home.dashboard.feed.pr.review'),
      test:            t('home.dashboard.feed.pr.test')
    }
  end

  def render_loading_skeleton(lines = 3)
    lines.times.map { '<div class="h-4 bg-gray-100 rounded animate-pulse my-2"></div>' }.join.html_safe
  end

  def page_title
    content_for?(:title) ? "#{content_for(:title)} · Gitskiff" : 'Gitskiff'
  end

  def title(page_title, repo = nil)
    content_for(:title) { repo ? "#{page_title} · #{repo.display_content('name_with_namespace')}" : page_title rescue page_title }
  end

  def flash_class(type)
    base = 'pointer-events-auto flex items-center w-full px-4 py-3 rounded-xl shadow-lg text-sm ' \
           'backdrop-blur-xl border'
    map  = { 'notice' => 'bg-green-100/70 text-green-900 border-green-300/50',
             'alert'  => 'bg-red-100/70 text-red-900 border-red-300/50',
             'info'   => 'bg-blue-100/70 text-blue-900 border-blue-300/50' }
    "#{base} #{map.fetch(type.to_s, 'bg-white/70 border-white/60 text-gray-900')}"
  end

  def flash_message_content(message)
    segments = message.to_s.split(/(?:"([^"\n]+)"|(?<![\p{L}\p{N}_])'([^\n]+?)'(?![\p{L}\p{N}_])|“([^”\n]+)”|‘([^’\n]+)’|「([^」\n]+)」|『([^』\n]+)』)/)
    safe_join(segments.each_with_index.map do |segment, index|
      index.odd? ? tag.em(tag.strong(segment)) : segment
    end)
  end

  def time_ago_label(time)
    return '' if time.blank?
    diff = Time.current - time.to_time
    case diff
    when 0...60
      t('repos.time_ago.just_now')
    when 60...3600
      t('repos.time_ago.minutes_ago', count: (diff / 60).floor)
    when 3600...86400
      t('repos.time_ago.hours_ago', count: (diff / 3600).floor)
    when 86400...(86400 * 30)
      t('repos.time_ago.days_ago', count: (diff / 86400).floor)
    when (86400 * 30)...(86400 * 365)
      t('repos.time_ago.months_ago', count: (diff / 86400 / 30).floor)
    else
      t('repos.time_ago.years_ago', count: (diff / 86400 / 365).floor)
    end
  end
end
