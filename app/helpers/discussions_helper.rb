# frozen_string_literal: true

# Activities / comments / attachments panel (app/views/discussions/), shared
# by team tickets, repo issues and team KB docs.
module DiscussionsHelper
  # Ticket / KB doc attributes whose set / change logs render generically as
  # "set <attr> to <after>" / "changed <attr> from <before> to <after>"
  GENERIC_ATTR_LOG = /\Aticket_(set|change)_(top_level|branch|plan_started_at|deadline|title|started_at|finished_at|
                        assignee|state|type|repo|sprint|priority|parent|custom_value)\z/x

  # Logs whose values are too long to inline (Markdown bodies)
  HIDDEN_VALUE_LOGS = %w[ticket_change_description ticket_change_custom_multiline kb_doc_update_content].freeze

  # Discussion route for the subject, e.g. discussion_path(ticket, :comments)
  # or discussion_path(doc, :comment, comment.id). Tickets resolve to the repo
  # issue routes inside a repo, the team ticket routes otherwise.
  def discussion_path(subject, name, *ids, **query)
    prefix, args =
      case subject
      when WikiEntry then [ 'team_kb_doc', [ params[:namespace] ] ]
      when Ticket
        repo_ticket_context? ? [ 'repo_issue', [ params[:namespace], params[:repo_path] ] ] : [ 'team_ticket', [ params[:namespace] ] ]
      else raise ArgumentError, "Unsupported discussion subject: #{subject.class.name}"
      end

    public_send("#{prefix}_#{name}_path", *args, subject.id, *ids, query)
  end

  # A comment body: the comment pipeline links @user / #ticket references.
  # Every comment row is a turbo frame (inline edit), so links that stay on the
  # site are told to leave it; external ones already open a new tab.
  def discussion_comment_html(comment, subject)
    html = markup_s(comment.body, pipeline: :comment, repo: (subject.repo if subject.try(:in_repo?)))
    fragment = Nokogiri::HTML5.fragment(html)
    fragment.css('a[href]').each { |link| link['data-turbo-frame'] = '_top' if link['target'].blank? }
    fragment.to_html.html_safe
  end

  # mention_candidates endpoint for the comment editors of subject; nil where
  # comments notify nobody (KB docs), which leaves the autocomplete off
  def discussion_mention_url(subject)
    discussion_path(subject, :mention_candidates) if subject.is_a?(Ticket)
  end

  # One activity log line (without the actor), escaped and wrapped in markup
  # by the *_html locale templates.
  # @param fields [Hash{Integer => TicketField}] preloaded custom fields
  def discussion_activity_html(log, fields = {})
    name   = OperateLogs::ActionCode.name_for(log.state_type).to_s
    before = activity_value(log, :before)
    after  = activity_value(log, :after)

    if HIDDEN_VALUE_LOGS.include?(name)
      return t("discussions.activities.actions.#{name}_html", attr: activity_attr(name, log, fields))
    end

    if (match = GENERIC_ATTR_LOG.match(name))
      attr = activity_attr(match[2], log, fields)
      return t('discussions.activities.generic.clear_html', attr:) if after.blank?
      return t('discussions.activities.generic.set_html', attr:, after:) if match[1] == 'set' || before.blank?

      return t('discussions.activities.generic.change_html', attr:, before:, after:)
    end

    # Ticket#link_to_commit stores "<repo_id>-<sha>": show the short sha,
    # linked to the commit while the repository still exists
    after = linked_commit_html(after) if name == 'ticket_link_commit'

    # The KB root has no folder record (nil value)
    if name == 'kb_doc_move'
      before = before.presence || t('discussions.activities.kb_root')
      after  = after.presence || t('discussions.activities.kb_root')
    end

    t("discussions.activities.actions.#{name}_html", before:, after:, attr: activity_attr(name, log, fields),
                                                     default: t('discussions.activities.unknown'))
  end

  def discussion_rename_titles(log)
    { before: activity_value(log, :before), after: activity_value(log, :after) }
  end

  private

  def linked_commit_html(value)
    repo_id, sha = value.to_s.split('-', 2)
    return value if sha.blank?

    repo = Repo.find_by(id: repo_id)
    return sha.first(8) unless repo

    link_to(sha.first(8), repo_commit_path(repo.namespace.path, repo.path, sha), class: 'font-mono')
  end

  def activity_value(log, side)
    snapshot = log.public_send("#{side}_change_value")
    return snapshot if snapshot.present?

    record = log.public_send("#{side}_change")
    record && (record.try(:name).presence || record.try(:title).presence || record.try(:iid)).to_s
  end

  def activity_attr(key, log, fields)
    if log.ticket_field_id.present?
      field = fields[log.ticket_field_id]
      return field.display_name if field
    end
    attr_key = key.delete_prefix('ticket_change_').delete_prefix('ticket_set_')
    t("discussions.activities.attrs.#{attr_key}", default: attr_key.humanize)
  end
end
