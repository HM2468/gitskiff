# frozen_string_literal: true

require_relative '../../test_helper'

# Notification mail for the events an API call can trigger: ticket created /
# assigned / state changed, the actor never being mailed about their own
# action, a comment @mention on a repo issue and the one-click unsubscribe
# link. Rendering of every mail type is covered by test/mailers; this suite
# checks real delivery through the EventBus pipeline (Sidekiq inline →
# ActionMailer :test deliveries, read via IntegrationTests::MailInbox — see
# docs/testing/integration_test_plan.md §4).
#
# The actor is alice; mail goes to bob (the assignee / mentioned member).
# Cases are non-transactional, so tickets, repos and markers are uniquified
# per case.
class NotificationMailsIntegrationTest < IntegrationTests::TestCase
  include IntegrationTests::MailInbox

  def team_base = "/teams/#{team_path}"

  # The API never sets I18n.locale, so a request keeps whatever the last HTML
  # request on this fiber left behind (ApplicationController#set_locale stores
  # the signed-in user's locale fiber-locally); without a pin the type and
  # state names baked into the event payload follow the lane's test order.
  # The mails themselves are rendered in the recipient's stored locale
  # (Dispatcher::Router), which the fresh users of this suite have as :en.
  setup :pin_request_locale
  teardown :restore_request_locale

  def pin_request_locale
    @previous_locale = I18n.locale
    I18n.locale = :en
  end

  def restore_request_locale
    I18n.locale = @previous_locale
  end

  # The member the mails go to (never the actor)
  def recipient = bob

  def a_type
    @a_type ||= api_get("#{team_base}/ticket_types").tap { |r| assert_status 200, r }.json
                             .find { |t| t['type_name'] != 'repo_issue' } ||
                 flunk("#{team_path} needs a team ticket type")
  end

  def create_ticket_via_api(**attrs)
    resp = api_post("#{team_base}/tickets", { title: "itest-mail-#{SecureRandom.hex(4)}",
                                              ticket_type_id: a_type['id'] }.merge(attrs))
    assert_status 201, resp
    resp.json
  end

  # Mails about one ticket: every ticket / comment subject names the bare
  # ident ("ISSUE-12" — the "#" was dropped from idents), as a reference of
  # its own: the shared boundaries keep ISSUE-1 from matching ISSUE-12 or
  # XISSUE-1. to: the mailbox, the recipient by default
  def mails_about(ident, to: recipient.email)
    pattern = /#{Gitskiff::Regex::TICKET_IDENT_REF_BEFORE}#{Regexp.escape(ident)}#{Gitskiff::Regex::TICKET_IDENT_REF_AFTER}/
    mails_to(to).select { |m| m.subject.match?(pattern) }
  end

  # [site] subject prefix, HTML + text parts, a link to the resource,
  # one-click unsubscribe headers. Returns the mail.
  def assert_notification_mail(mail, resource)
    assert_match(/\A\[[^\]]+\] /, mail.subject)
    refute_nil mail.html_part, 'HTML part missing'
    refute_nil mail.text_part, 'text part missing'
    if resource['html_url']
      assert_includes mail.html_part.decoded, URI(resource['html_url']).path, 'mail does not link to the resource'
    end
    assert_match %r{\A<https?://.+/-/unsubscribe/[^>]+>\z}, mail['List-Unsubscribe'].to_s
    assert_equal 'List-Unsubscribe=One-Click', mail['List-Unsubscribe-Post'].to_s
    mail
  end

  # --- tests --------------------------------------------------------------

  def test_ticket_created_mails_the_assignee
    ticket = create_ticket_via_api(assignee_id: recipient.id)

    mail = assert_mail_delivered(to: recipient.email, subject_includes: ticket['ident'])
    assert_includes mail.subject, ticket['title']
    assert_notification_mail(mail, ticket)
  end

  def test_ticket_assigned_mails_the_new_assignee
    ticket = create_ticket_via_api
    resp = api_patch("#{team_base}/tickets/#{ticket['ident']}", { assignee_id: recipient.id })
    assert_status 200, resp

    mail = assert_mail_delivered(to: recipient.email, subject_includes: ticket['ident'])
    assert_notification_mail(mail, ticket)
  end

  def test_ticket_state_changed_mails_the_assignee
    ticket = create_ticket_via_api(assignee_id: recipient.id)
    states = api_get("#{team_base}/ticket_states", ticket_type_id: ticket['ticket_type_id']).json
    other = states.find { |s| s['id'] != ticket['state_id'] } or skip('ticket type has a single state')
    resp = api_patch("#{team_base}/tickets/#{ticket['ident']}", { state_id: other['id'] })
    assert_status 200, resp

    # ticket.created, then ticket.state_changed
    mails = mails_about(ticket['ident'])
    assert_operator mails.size, :>=, 2, "expected created + state_changed mails, subjects: #{mails.map(&:subject).inspect}"
    changed = mails.find { |m| m.subject.include?(other['name'].to_s) } ||
              flunk("no mail names state #{other['name']}")
    assert_notification_mail(changed, ticket)
  end

  def test_actor_is_not_mailed_about_their_own_action
    ticket = create_ticket_via_api(assignee_id: recipient.id)

    refute_empty mails_about(ticket['ident']), 'the assignee was not mailed at all'
    own = mails_about(ticket['ident'], to: alice.email)
    assert_empty own, 'the actor was mailed about their own action'
  end

  def test_issue_comment_mention_mails_the_mentioned_user
    repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-mail')
    base = repo_url(repo.path_with_namespace)
    resp = api_post("#{base}/issues", { title: "itest-mail-#{SecureRandom.hex(4)}" })
    assert_status 201, resp
    issue = resp.json

    marker = "itest-comment-#{SecureRandom.hex(4)}"
    resp = api_post("#{base}/issues/#{issue['ident']}/comments",
                    { body: "@#{recipient.username} please take a look #{marker}" })
    assert_status 201, resp

    mail = assert_mail_delivered(to: recipient.email, subject_includes: issue['ident'])
    assert_includes mail.text_part.decoded, marker, 'mail does not quote the comment'
    assert_notification_mail(mail, issue)
  end

  # The mail quotes the comment, so a mention reaches only users who can read
  # the issue, by username only: an outsider is mailed neither for their
  # username nor for a display name, and code / quotes notify nobody.
  def test_issue_comment_mention_skips_outsiders_names_and_code
    repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-mail-private')
    base = repo_url(repo.path_with_namespace)
    resp = api_post("#{base}/issues", { title: "itest-mail-#{SecureRandom.hex(4)}" })
    assert_status 201, resp
    issue = resp.json

    outsider = IntegrationTests::Fixtures.create_user('itest-outsider')
    named = IntegrationTests::Fixtures.create_user('itest-named')
    display = "itestdisplay#{SecureRandom.hex(3)}"
    named.update_columns(name: display)
    body = "@#{outsider.username} @#{display} `@#{recipient.username}`\n\n> @#{recipient.username} quoted"

    resp = api_post("#{base}/issues/#{issue['ident']}/comments", { body: })
    assert_status 201, resp

    assert_empty mails_to(outsider.email), 'an outsider without access was mailed'
    assert_empty mails_to(named.email), 'a display name mention mailed its user'
    assert_empty mails_about(issue['ident']), 'a mention in code or a quote mailed the member'
  end

  # A team of its own (alice commenting, the given members mentioned) with a
  # repo issue: the cases below change notification state of their users.
  # Returns [issue, comments API path].
  def mention_issue(prefix, members)
    team = IntegrationTests::Fixtures.create_team(prefix, members: { alice => TeamRole::DEVELOPER, **members })
    repo = IntegrationTests::Fixtures.create_repo(team, path: prefix, user: administrator)
    base = repo_url(repo.path_with_namespace)
    resp = api_post("#{base}/issues", { title: "#{prefix}-#{SecureRandom.hex(4)}" })
    assert_status 201, resp
    [ resp.json, "#{base}/issues/#{resp.json['ident']}/comments" ]
  end

  def mention_mails(user, issue)
    mails_about(issue['ident'], to: user.email)
  end

  # The mentions of a new comment are frozen in its event and recorded; an edit
  # mails only users it newly mentions, as the editor — re-saving, repeating
  # or removing and re-adding a mention mails nobody again
  def test_comment_edits_mail_only_newly_mentioned_users
    first  = IntegrationTests::Fixtures.create_user('itest-mention-first')
    second = IntegrationTests::Fixtures.create_user('itest-mention-second')
    issue, comments = mention_issue('itest-mention-edit', first => TeamRole::MEMBER, second => TeamRole::MEMBER)

    resp = api_post(comments, { body: "draft for @#{first.username}" })
    assert_status 201, resp
    comment = Comment.find(resp.json['id'])
    assert_equal [ first.id ], comment.mention_notified_user_ids
    event = NotifyEvent.find_by!(event_key: 'comment.created', subject_type: 'Comment', subject_id: comment.id.to_s)
    assert_equal [ first.id ], event.metadata['mentioned_user_ids']
    assert_equal 1, mention_mails(first, issue).size

    [ "draft for @#{first.username}, reworded", 'mention removed', "back to @#{first.username}" ].each do |body|
      assert_status 200, api_patch("#{comments}/#{comment.id}", { body: })
    end
    assert_equal 1, mention_mails(first, issue).size, 'an edit mailed a user mentioned before'
    assert_empty mention_mails(second, issue)

    assert_status 200, api_patch("#{comments}/#{comment.id}", { body: "@#{first.username} and @#{second.username}" })
    mail = mention_mails(second, issue).sole
    assert_match(/mentioned you/, mail.subject)
    assert_equal 1, mention_mails(first, issue).size
    assert_equal [ first.id, second.id ], comment.reload.mention_notified_user_ids

    # Its one-click unsubscribe switches off the comment mail it is governed by
    token = mail['List-Unsubscribe'].to_s[%r{/unsubscribe/([^>]+)>}, 1]
    assert_equal 'comment.created', EventBus::Preferences::UnsubscribeToken.resolve(token)&.last
  end

  # comment.mentions_added follows the comment preferences and is no settings
  # row of its own: comment mail off, the edit mention reaches the inbox only
  def test_edit_mentions_follow_the_comment_preferences
    muted = IntegrationTests::Fixtures.create_user('itest-mention-muted')
    issue, comments = mention_issue('itest-mention-pref', muted => TeamRole::MEMBER)
    EventBus::Preferences::UserSettings.new(muted).update!('comment.created', 'email', false)
    refute_includes EventBus::Registry.user_configurable_keys, 'comment.mentions_added'

    resp = api_post(comments, { body: 'no mention yet' })
    assert_status 201, resp
    assert_status 200, api_patch("#{comments}/#{resp.json['id']}", { body: "now @#{muted.username}" })

    assert_empty mention_mails(muted, issue), 'comment mail is off, yet the edit mention mailed'
    inbox = NotifyDelivery.database_inbox(muted).joins(:notify_event)
                          .where(notify_events: { event_key: 'comment.mentions_added' })
    assert inbox.exists?, 'the edit mention did not reach the inbox'
  end

  # GET only (the confirmation page): a POST would really unsubscribe
  def test_unsubscribe_link_opens_the_confirmation_page
    ticket = create_ticket_via_api(assignee_id: recipient.id)
    mail = assert_mail_delivered(to: recipient.email, subject_includes: ticket['ident'])
    link = mail['List-Unsubscribe'].to_s.delete_prefix('<').delete_suffix('>')

    get URI(link).path
    assert_response :ok
    get "#{URI(link).path}tampered"
    assert_response :not_found
  end

  # The POST really unsubscribes, so it runs on a recipient and team of its
  # own; it turns off that one event's mail and nothing else
  def test_unsubscribe_post_stops_mail_for_that_event_only
    subscriber = IntegrationTests::Fixtures.create_user('itest-unsub')
    team = IntegrationTests::Fixtures.create_team(
      'itest-unsub', members: { alice => TeamRole::DEVELOPER, subscriber => TeamRole::MEMBER }
    )
    type = team.ticket_types.find_by!(type_name: 'issue')
    create = lambda do |**attrs|
      resp = api_post("/teams/#{team.path}/tickets",
                      { title: "itest-unsub-#{SecureRandom.hex(4)}", ticket_type_id: type.id }.merge(attrs))
      assert_status 201, resp
      resp.json
    end
    about = ->(ticket) { mails_about(ticket['ident'], to: subscriber.email) }

    first = create.call(assignee_id: subscriber.id)
    mail = assert_mail_delivered(to: subscriber.email, subject_includes: first['ident'])
    path = URI(mail['List-Unsubscribe'].to_s.delete_prefix('<').delete_suffix('>')).path

    post path
    assert_response :ok
    pref = NotifyPreference.find_by!(user: subscriber, event_key: 'ticket.created', channel: 'email')
    assert_equal false, pref.enabled
    post path
    assert_response :ok, 'a repeated one-click POST is harmless'
    post "#{path}tampered"
    assert_response :not_found

    second = create.call(assignee_id: subscriber.id)
    assert_empty about.call(second), 'no more ticket.created mail'
    event = NotifyEvent.find_by!(event_key: 'ticket.created', subject_type: 'Ticket', subject_id: second['id'].to_s)
    assert NotifyDelivery.exists?(notify_event: event, channel: 'database', recipient: subscriber),
           'the inbox still gets the event'

    third = create.call
    assert_status 200, api_patch("/teams/#{team.path}/tickets/#{third['ident']}", { assignee_id: subscriber.id })
    refute_empty about.call(third), 'other events still mail'
  end
end
