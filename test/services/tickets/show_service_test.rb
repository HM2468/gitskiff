# frozen_string_literal: true

require 'test_helper'

class Tickets::ShowServiceTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def ticket = @ticket ||= create_ticket!(team: team, user: user, title: 'test show')

  setup do
    ensure_owner_membership!(team, user)
    ticket
  end

  test 'returns the ticket with its field values preloaded' do
    resp = Tickets::ShowService.new(team, user, { id: ticket.id }).call

    assert resp.success?, resp.message
    assert_equal ticket.id, resp.payload[:ticket].id
    refute_empty resp.payload[:field_values]
    assert_includes resp.payload[:field_values].map(&:field_id), deadline_field(task_field_set(team)).id
  end

  test 'returns 404 for tickets outside the team or missing' do
    resp = Tickets::ShowService.new(team, user, { id: 999_999_999 }).call
    assert resp.error?
    assert_equal 404, resp.http_status
  end

  test 'skips tickets in the recycle bin' do
    ticket.soft_delete!(user.id)

    resp = Tickets::ShowService.new(team, user, { id: ticket.id }).call
    assert resp.error?
    assert_equal 404, resp.http_status
  end

  test 'denies anonymous users' do
    resp = Tickets::ShowService.new(team, nil, { id: ticket.id }).call
    assert resp.error?
    assert_equal 403, resp.http_status
  end
end
