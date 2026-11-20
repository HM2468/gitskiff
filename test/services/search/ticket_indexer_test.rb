require 'test_helper'

class Search::TicketIndexerTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  setup do
    @user = fixture_user
    @team = fixture_team
    ensure_owner_membership!(@team, @user)
    @ticket = create_ticket!(team: @team, user: @user, title: 'Quasar guide')
  end

  test 'field saves maintain dynamic title and description snapshots in the transaction' do
    snapshot = TicketSearch.find(@ticket.id)
    assert_equal 'Quasar guide', snapshot.title
    assert_equal 'created by test', snapshot.body
    @ticket.description = 'Nebula configuration'
    assert_equal 'Nebula configuration', snapshot.reload.body
    @ticket.title = 'Pulsar guide'
    assert_equal 'Pulsar guide', snapshot.reload.title
  end

  test 'unchanged upserts do not rewrite the row' do
    original = TicketSearch.find(@ticket.id).updated_at
    travel 1.minute do
      Search::TicketIndexer.call(@ticket)
      assert_equal original, TicketSearch.find(@ticket.id).updated_at
    end
  end

  test 'field IDs are resolved separately for each ticket type' do
    type = TicketType.for_team(@team).where.not(id: @ticket.field_set_id).find_by!(type_name: TicketType::TICKET_TYPE_BUG)
    other = create_ticket!(team: @team, user: @user, field_set: type, title: 'Dynamic bug title')
    assert_not_equal @ticket.field_value_for('cf_title').field_id, other.field_value_for('cf_title').field_id
    assert_equal 'Dynamic bug title', TicketSearch.find(other.id).title
    assert_equal 'Quasar guide', TicketSearch.find(@ticket.id).title
  end

  test 'destroying the description value clears the body' do
    @ticket.field_value_for('cf_description').destroy!
    assert_equal '', TicketSearch.find(@ticket.id).body
  end

  test 'source rollback also rolls back the search snapshot' do
    Ticket.transaction(requires_new: true) do
      @ticket.description = 'rollbackmarker'
      assert_equal 'rollbackmarker', TicketSearch.find(@ticket.id).body
      raise ActiveRecord::Rollback
    end
    assert_equal 'created by test', TicketSearch.find(@ticket.id).body
  end

  test 'backfill repairs callback-bypassing writes and can be repeated' do
    @ticket.field_value_for('cf_description').update_columns(value_text: 'backfillmarker')
    Search::TicketIndexer.backfill(team_id: @team.id)
    assert_equal 'backfillmarker', TicketSearch.find(@ticket.id).body
    original = TicketSearch.find(@ticket.id).updated_at
    Search::TicketIndexer.backfill(team_id: @team.id)
    assert_equal original, TicketSearch.find(@ticket.id).updated_at
  end

  test 'foreign key cascades when a source ticket is physically deleted' do
    @ticket.delete
    assert_not TicketSearch.exists?(@ticket.id)
  end
end
