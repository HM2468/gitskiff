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

  # Presenter output ({title, body_md, url}) rendered in the current locale,
  # so history follows the reader's language switch.
  def inbox_presentation(delivery)
    @inbox_presentations ||= {}
    @inbox_presentations[delivery.id] ||=
      (delivery.payload['event'].present? && Dispatcher::Router.build_presentation(delivery.payload)) || {}
  end

  # Rows written before payloads were fixed carry an empty payload
  def inbox_event_key(delivery)
    delivery.payload['event'].presence || delivery.notify_event&.event_key
  end

  def inbox_icon(delivery)
    category = EventBus::Registry.fetch(inbox_event_key(delivery))&.dig(:category)
    CATEGORY_ICONS.fetch(category, :notification)
  end

  # Subject title (ticket / PR / release name); falls back to the event sentence
  def inbox_subject_label(delivery)
    subject = delivery.payload['subject'] || {}
    subject['title'].presence || subject['name'].presence || inbox_action_label(delivery)
  end

  # Presenter sentence ("Alice assigned you …"), else the event name
  def inbox_action_label(delivery)
    inbox_presentation(delivery)['title'].presence || inbox_event_label(delivery)
  end

  def inbox_event_label(delivery)
    key = inbox_event_key(delivery)
    EventBus::Registry.fetch(key) ? EventBus::Registry.label(key) : key
  end

  def inbox_reason_label(delivery)
    t("inbox.reasons.#{delivery.reason}", default: nil) if delivery.reason.present?
  end

  # Where the thread lives: repo when present, else team
  def inbox_context_label(delivery)
    payload = delivery.payload
    payload.dig('subject', 'repo', 'name_with_namespace').presence ||
      payload.dig('subject', 'repo', 'name').presence ||
      payload.dig('team', 'name').presence
  end

  def inbox_badge_text(count)
    count > EventBus::InboxService::BADGE_CAP ? "#{EventBus::InboxService::BADGE_CAP}+" : count.to_s
  end
end
