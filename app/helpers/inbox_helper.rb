# frozen_string_literal: true

module InboxHelper
  CATEGORY_ICONS = {
    'ticket'       => :ticket,
    'comment'      => :comment,
    'pull_request' => :pr,
    'repo'         => :release,
    'sprint'       => :sprint_start,
    'team'         => :team_line
  }.freeze

  LINK_CLASS = 'relative z-10 hover:underline'

  def inbox_entry(delivery)
    @inbox_entries ||= {}
    @inbox_entries[delivery.id] ||=
      EventBus::InboxEntry.new(delivery.payload, event_key: inbox_event_key(delivery), recipient_id: delivery.recipient_id)
  end

  # Mail presentation (title / body_md / url) in the viewer's locale, so the
  # detail dialog shows exactly the notification mail content; nil for empty payloads
  def inbox_presentation(delivery)
    @inbox_presentations ||= {}
    return @inbox_presentations[delivery.id] if @inbox_presentations.key?(delivery.id)

    @inbox_presentations[delivery.id] =
      (Dispatcher::Router.build_presentation(delivery.payload) if delivery.payload['event'].present?)
  end

  # Mail-list row: the mail subject (without the site prefix) and a one-line body preview
  def inbox_title(delivery)
    inbox_presentation(delivery)&.dig('title').presence || inbox_sentence_text(delivery)
  end

  def inbox_preview(delivery, limit: 200)
    inbox_markdown_preview(inbox_presentation(delivery)&.dig('body_md'), limit:)
  end

  # Rows written before payloads were fixed carry an empty payload
  def inbox_event_key(delivery)
    delivery.payload['event'].presence || delivery.notify_event&.event_key
  end

  def inbox_icon(delivery)
    CATEGORY_ICONS.fetch(inbox_entry(delivery).category, :notification)
  end

  def inbox_event_label(delivery)
    key = inbox_event_key(delivery)
    EventBus::Registry.fetch(key) ? EventBus::Registry.label(key) : key
  end

  # "<actor> assigned <Bug #C9XG5A> to you" with actor / object / member / team linked;
  # legacy rows fall back to the event name
  def inbox_sentence_html(delivery)
    entry = inbox_entry(delivery)
    event = inbox_event_label(delivery)
    return event if entry.blank?

    vars = {
      actor:  inbox_link(entry.actor && EventBus::InboxEntry::Link.new(label: entry.actor.name, path: entry.actor.path),
                         fallback: t('inbox.entry.someone'), extra_class: 'font-semibold text-gray-900'),
      target: inbox_link(entry.object, fallback: event, extra_class: 'font-medium text-(--color-primary)'),
      member: inbox_link(entry.member, fallback: t('inbox.entry.someone'), extra_class: 'font-medium text-gray-900'),
      team:   inbox_link(entry.team, fallback: '', extra_class: 'font-medium text-gray-900'),
      event:
    }.merge(entry.sentence_vars)
    key = "inbox.entry.#{entry.sentence_key}_html"
    t(I18n.exists?(key) ? key : 'inbox.entry.generic_html', **vars)
  end

  # Plain-text sentence for places that are themselves one big link
  def inbox_sentence_text(delivery)
    strip_tags(inbox_sentence_html(delivery).to_s)
  end

  def inbox_link(link, fallback:, extra_class: nil)
    label = link&.label.presence || fallback
    return label if link&.path.blank?

    link_to label, link.path, class: [ LINK_CLASS, extra_class ].compact.join(' '), data: { turbo_frame: '_top' }
  end

  def inbox_actor_avatar(delivery, size: :md, link: true)
    actor = inbox_entry(delivery).actor
    return remix_icon(inbox_icon(delivery), extra_class: 'text-lg leading-none text-gray-400') if actor.nil?

    avatar = ui_avatar(actor.name.presence || '?', size:)
    if actor.avatar_url.present? && !actor.avatar_url.include?('no_avatar')
      image = image_tag actor.avatar_url, alt: actor.name,
        class: "#{size == :sm ? 'w-6 h-6' : 'w-8 h-8'} rounded-full object-cover",
        onerror: "var fallback=this.nextElementSibling;fallback.classList.remove('hidden');this.remove()"
      avatar = safe_join([image, tag.div(avatar, class: 'hidden')])
    end
    return avatar if !link || actor.path.blank?

    link_to avatar, actor.path, class: 'relative z-10 block', data: { turbo_frame: '_top' }, title: actor.name
  end

  BODY_TAGS  = %w[p br strong em del s code pre blockquote ul ol li a h1 h2 h3 h4 table thead tbody tr th td].freeze
  BODY_ATTRS = %w[href title].freeze

  # User markdown (comment / release body) as sanitized HTML
  def inbox_markdown_html(text)
    return if text.blank?

    # Commonmarker 2 enables autolink / table / strikethrough by default; the
    # inbox allows a compact tag set, passed explicitly
    sanitize(Commonmarker.to_html(text, options: { render: { unsafe: false } }), tags: BODY_TAGS, attributes: BODY_ATTRS)
  end

  # Plain one-line preview of user markdown
  def inbox_markdown_preview(text, limit: 200)
    text.to_s.strip_markdown.squish.truncate(limit)
  end

  # Local path for "Open"; nil when the payload has nothing linkable
  def inbox_target_path(delivery)
    inbox_entry(delivery).target_path
  end

  def inbox_badge_text(count)
    count > EventBus::InboxService::BADGE_CAP ? "#{EventBus::InboxService::BADGE_CAP}+" : count.to_s
  end
end
