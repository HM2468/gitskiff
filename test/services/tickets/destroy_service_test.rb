# frozen_string_literal: true

require 'test_helper'

class Tickets::DestroyServiceTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def ticket = @ticket ||= create_ticket!(team: team, user: user, title: 'test destroy')

  setup do
    ensure_owner_membership!(team, user)
    ticket
  end

  def call(params = {})
    Tickets::DestroyService.new(team, user, params).call
  end

  test 'soft-deletes by default (moves to the recycle bin)' do
    resp = call(id: ticket.id)

    assert resp.success?, resp.message
    assert ticket.reload.in_recycle_bin?
    refute Ticket.active.exists?(ticket.id)
    assert Ticket.deleted.exists?(ticket.id)
  end

  test 'permanently destroys tickets already in the recycle bin when hard: true' do
    ticket.soft_delete!(user.id)

    resp = call(id: ticket.id, hard: true)

    assert resp.success?, resp.message
    refute Ticket.exists?(ticket.id)
  end

  test 'falls back to a soft delete when hard: true on an active ticket' do
    resp = call(id: ticket.id, hard: true)

    assert resp.success?, resp.message
    assert ticket.reload.in_recycle_bin?
    assert Ticket.exists?(ticket.id)
  end

  test 'returns 404 for missing tickets' do
    resp = call(id: 999_999_999)
    assert resp.error?
    assert_equal 404, resp.http_status
  end

  test 'denies users without permission' do
    resp = Tickets::DestroyService.new(team, nil, id: ticket.id).call
    assert resp.error?
    assert_equal 403, resp.http_status
  end
end
