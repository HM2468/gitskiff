# frozen_string_literal: true

require_relative '../../test_helper'

# Inbox fanout and its Web read/preferences actions use a class-owned team
# and user so totals and preferences are isolated from other lanes.
class InboxIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:recipient) { IntegrationTests::Fixtures.create_user('itest-inbox-recipient') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-inbox', members: { alice => TeamRole::DEVELOPER, recipient => TeamRole::MEMBER }
    )
  end

  def create_assigned_ticket
    type = team.ticket_types.find_by!(type_name: 'issue')
    response = api_post("/teams/#{team.path}/tickets",
                        { title: "itest inbox #{SecureRandom.hex(4)}", ticket_type_id: type.id,
                          assignee_id: recipient.id }, token: token_for(alice))
    assert_status 201, response
    ticket = response.json
    event = NotifyEvent.find_by!(team_id: team.id, event_key: 'ticket.created',
                                 subject_type: 'Ticket', subject_id: ticket['id'].to_s)
    [ ticket, event ]
  end

  def test_ticket_event_creates_inbox_thread_and_opening_it_marks_read
    ticket, event = create_assigned_ticket
    delivery = NotifyDelivery.find_by!(notify_event: event, channel: 'database', recipient: recipient)
    assert delivery.delivered?
    assert delivery.inbox_direct?, 'assignment is a direct inbox notification'

    sign_in recipient
    get "/#{recipient.username}/home/inbox"
    assert_response :success
    assert_includes response.body, ticket['title']

    get "/#{recipient.username}/home/inbox/#{delivery.id}"
    assert_response :redirect
    assert delivery.reload.inbox_read?
  end

  # The header bell dropdown (lazy turbo-frame, GET .../home/inbox/recent):
  # shows only the latest PAGE_SIZE_SM threads, newest first, and is private.
  def test_recent_bell_dropdown_shows_only_the_latest_threads
    created_tickets = (PageSizes::PAGE_SIZE_SM + 2).times.map { create_assigned_ticket.first }

    sign_in recipient
    get "/#{recipient.username}/home/inbox/recent"
    assert_response :success

    created_tickets.last(PageSizes::PAGE_SIZE_SM).each do |t|
      assert_includes response.body, t['title'], 'one of the latest threads is missing from the dropdown'
    end
    created_tickets.first(created_tickets.size - PageSizes::PAGE_SIZE_SM).each do |t|
      refute_includes response.body, t['title'], 'the dropdown is capped to the latest threads only'
    end

    reset!
    get "/#{recipient.username}/home/inbox/recent"
    assert_response :redirect
    assert_match %r{/login}, response.location
  end

  def test_disabling_database_notifications_stops_future_inbox_deliveries
    sign_in recipient
    patch "/#{recipient.username}/settings/notifications",
          params: { event_key: '*', channel: 'database', enabled: '0' }
    assert_response :see_other
    assert_equal false, NotifyPreference.find_by!(user: recipient, event_key: '*', channel: 'database').enabled

    _ticket, event = create_assigned_ticket
    assert_not NotifyDelivery.exists?(notify_event: event, channel: 'database', recipient: recipient)
  end
end
