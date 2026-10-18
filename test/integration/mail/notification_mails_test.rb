# frozen_string_literal: true

require_relative 'mail_e2e_helper'

# Notification mail for the events an API call can trigger: ticket created /
# assigned / state changed and a comment @mention on a repo issue (PRs and
# team members are read-only in the API). Rendering of every mail type is
# covered by test/mailers; this suite checks real delivery.
#
# The actor never gets their own notification, so mail goes to another team
# member: MAIL_E2E_RECIPIENT, or else the first assignee / author on the
# team's tickets that isn't the token owner. That user needs a primary email
# and email notifications switched on. Each test deletes its tickets / issues
# and the Mailpit messages it read.
class NotificationMailsE2ETest < MailE2E::TestCase
  # --- fixtures ----------------------------------------------------------

  def team_base = "/teams/#{MailE2E::Config.team}"

  def repo_base
    namespace_path, repo_path = MailE2E::Config.repo.split('/', 2)
    "/namespaces/#{namespace_path}/repos/#{repo_path}"
  end

  def a_type
    self.class.cache[:type] ||= api.get("#{team_base}/ticket_types").tap { |r| assert_status 200, r }.json
                                   .find { |t| t['type_name'] != 'repo_issue' } ||
                                flunk("#{MailE2E::Config.team} needs a team ticket type")
  end

  # {id, username} of the receiving team member
  def recipient
    self.class.cache[:recipient] ||= begin
      wanted = MailE2E::Config.recipient
      users = api.get("#{team_base}/tickets", per_page: 100).tap { |r| assert_status 200, r }.json
                 .flat_map { |t| [ t['assignee'], t['author'] ] }.compact
      users.find { |u| wanted ? u['username'] == wanted : u['id'] != me['id'] } ||
        skip(wanted ? "#{wanted} not found on #{MailE2E::Config.team} tickets" : 'no team member besides the token owner')
    end
  end

  def with_ticket(**attrs)
    resp = api.post("#{team_base}/tickets", { title: "e2e-mail-#{Time.now.to_i}-#{rand(1000)}",
                                              ticket_type_id: a_type['id'] }.merge(attrs))
    assert_status 201, resp
    ticket = resp.json
    yield ticket
  ensure
    api.delete("#{team_base}/tickets/#{ticket['ident']}") if ticket
  end

  def with_issue
    skip "#{MailE2E::Config.repo} not found (set MAIL_E2E_REPO)" unless api.get(repo_base).status == 200

    resp = api.post("#{repo_base}/issues", { title: "e2e-mail-#{Time.now.to_i}-#{rand(1000)}" })
    assert_status 201, resp
    issue = resp.json
    yield issue, "#{repo_base}/issues/#{issue['ident']}"
  ensure
    api.delete("#{repo_base}/issues/#{issue['ident']}") if issue
  end

  # --- mail helpers --------------------------------------------------------

  # Mails about one ticket: every ticket / comment subject names "#<ident>"
  # (the digit guard keeps OPENAI-1 from matching OPENAI-12)
  def mails_about(ident, count: 1, &filter)
    pattern = /##{Regexp.escape(ident)}(?!\d)/
    wait_for_mail(%("#{ident}"), count:) { |m| m['Subject'].to_s.match?(pattern) && (filter.nil? || filter.call(m)) }
  end

  def recipient_mails(ident, count: 1)
    found = mails_about(ident, count:) { |m| !to_me?(m) }
    assert_operator found.size, :>=, count, lambda {
      "expected #{count} mail(s) about ##{ident} for #{recipient['username']} within #{MailE2E::Config.timeout}s " \
        '(Sidekiq running? server SMTP pointed at Mailpit? recipient has an email with notifications on?)'
    }
    found
  end

  # [site] subject prefix, HTML + text parts, a link to the ticket, one-click unsubscribe headers
  def assert_notification_mail(summary, ticket)
    assert_match(/\A\[[^\]]+\] /, summary['Subject'])
    mail = MailE2E::Mailpit.message(summary['ID'])
    refute_empty mail['HTML'].to_s, 'HTML part missing'
    refute_empty mail['Text'].to_s, 'text part missing'
    assert_includes mail['HTML'], URI(ticket['html_url']).path, 'mail does not link to the ticket' if ticket['html_url']

    headers = MailE2E::Mailpit.headers(summary['ID'])
    assert_match %r{\A<https?://.+/-/unsubscribe/[^>]+>\z}, headers['List-Unsubscribe']&.first
    assert_equal [ 'List-Unsubscribe=One-Click' ], headers['List-Unsubscribe-Post']
    mail
  end

  # --- tests -------------------------------------------------------------

  def test_ticket_created_mails_the_assignee
    with_ticket(assignee_id: recipient['id']) do |ticket|
      mail = assert_notification_mail(recipient_mails(ticket['ident']).first, ticket)
      assert_includes mail['Subject'], ticket['title']
    end
  end

  def test_ticket_assigned_mails_the_new_assignee
    with_ticket do |ticket|
      assert_status 200, api.patch("#{team_base}/tickets/#{ticket['ident']}", { assignee_id: recipient['id'] })

      assert_notification_mail(recipient_mails(ticket['ident']).first, ticket)
    end
  end

  def test_ticket_state_changed_mails_the_assignee
    with_ticket(assignee_id: recipient['id']) do |ticket|
      states = api.get("#{team_base}/ticket_states", ticket_type_id: ticket['ticket_type_id']).json
      other = states.find { |s| s['id'] != ticket['state_id'] } or skip('ticket type has a single state')
      assert_status 200, api.patch("#{team_base}/tickets/#{ticket['ident']}", { state_id: other['id'] })

      # ticket.created, then ticket.state_changed
      mails = recipient_mails(ticket['ident'], count: 2)
      changed = mails.find { |m| m['Subject'].include?(other['name'].to_s) } or flunk("no mail names state #{other['name']}")
      assert_notification_mail(changed, ticket)
    end
  end

  def test_actor_is_not_mailed_about_their_own_action
    with_ticket(assignee_id: recipient['id']) do |ticket|
      recipient_mails(ticket['ident'])
      assert_empty mails_about(ticket['ident'], count: 0) { |m| to_me?(m) }, 'the actor was mailed about their own action'
    end
  end

  def test_issue_comment_mention_mails_the_mentioned_user
    with_issue do |issue, url|
      marker = "e2e-comment-#{rand(100_000)}"
      assert_status 201, api.post("#{url}/comments", { body: "@#{recipient['username']} please take a look #{marker}" })

      mail = assert_notification_mail(recipient_mails(issue['ident']).first, issue)
      assert_includes mail['Text'], marker, 'mail does not quote the comment'
    end
  end

  # GET only (confirmation page): a POST would really unsubscribe the recipient
  def test_unsubscribe_link_opens_the_confirmation_page
    with_ticket(assignee_id: recipient['id']) do |ticket|
      mail = recipient_mails(ticket['ident']).first
      link = MailE2E::Mailpit.headers(mail['ID'])['List-Unsubscribe'].first.delete_prefix('<').delete_suffix('>')

      assert_equal 200, MailE2E::HTTP.call(:get, link).status
      assert_equal 404, MailE2E::HTTP.call(:get, "#{link}tampered").status
    end
  end
end
