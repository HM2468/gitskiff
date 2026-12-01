# frozen_string_literal: true

require 'test_helper'

# Ticket idents ("ISSUE-12", the Ident concern): numbered per team and type —
# team repository issues included — and looked up within the team.
class TicketIdentTest < ActiveSupport::TestCase
  setup do
    @user = IntegrationTests::Fixtures.alice
    @team = IntegrationTests::Fixtures.create_team('itest-ticket-ident', members: { @user => TeamRole::DEVELOPER })
  end

  def ticket(type_name: 'feature', title: 'Ident ticket')
    IntegrationTests::Fixtures.ticket(team: @team, user: @user, type_name:, title:)
  end

  test 'team tickets are counted per team even when bound to a repository' do
    assert_equal({ team_id: @team.id }, Ticket.new(team_id: @team.id, repo_id: 7).send(:ident_iid_scope))
    assert_equal({ repo_id: 7 }, Ticket.new(team_id: 0, repo_id: 7).send(:ident_iid_scope))

    first = ticket
    first.update_columns(repo_id: 7)
    assert_equal first.ident_iid + 1, ticket.ident_iid, 'a repository-bound ticket still counts in its team'
  end

  # No UI or API changes a ticket's type today (the title is a field of the
  # type); the renumbering guards the number's uniqueness if one ever does
  test 'a permanently deleted ticket never frees its number' do
    first = ticket
    last = ticket
    Ticket.unscoped.where(id: last.id).delete_all
    assert_equal last.ident_iid + 1, ticket.ident_iid

    # A number written directly is never handed out again
    first.update_columns(ident_iid: last.ident_iid + 10)
    assert_equal last.ident_iid + 11, ticket.ident_iid
  end

  test 'changing the type takes the next number of the new type' do
    bug = ticket(type_name: 'bug')
    feature = ticket
    bug_type = TicketType.for_team(@team).find_by!(type_name: 'bug')

    feature.field_set_id = bug_type.id
    feature.save!(validate: false)
    assert_equal bug.ident_iid + 1, feature.reload.ident_iid
    assert_equal "#{bug_type.ident_key}-#{bug.ident_iid + 1}", feature.ident
  end

  test 'a picker search by a bare number matches titles, never numbers across types' do
    target = ticket(title: 'Picker target')
    other_type = ticket(type_name: 'bug', title: 'Other type')
    other_type.update_columns(ident_iid: target.ident_iid)
    titled = ticket(title: "Release #{target.ident_iid} notes")
    scope = @team.tickets

    ids = scope.fuzzy_search("##{target.ident_iid}").ids
    assert_includes ids, titled.id
    assert_not_includes ids, other_type.id
    assert_includes scope.fuzzy_search(target.ident).ids, target.id, 'an ident still matches'
  end

  test 'where_team_ident resolves the key to the team type and the number within it' do
    target = ticket
    assert_equal target, Ticket.find_by_team_ident(@team, target.ident)
    assert_equal target, Ticket.find_by_team_ident(@team, "##{target.ident.downcase}")
    assert_nil Ticket.find_by_team_ident(@team, "#{target.ident}0")
    assert_nil Ticket.find_by_team_ident(@team, "ZZZZ-#{target.ident_iid}"), 'a key the team has no type for'
    assert_nil Ticket.find_by_team_ident(@team, 'not an ident')
  end
end
