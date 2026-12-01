# frozen_string_literal: true

require 'test_helper'

# Hit feedback for the ticket list: Search::Tickets::Headlines marks the
# hits in each row's title and adds a one-line body snippet only when the
# match lives in the description. Full-text marks are PG's own ts_headline
# marks, so they follow PG's stemming; substring queries mark the literal
# text; tickets without a snapshot row stay unmarked.
class Search::Tickets::HeadlinesTest < ActiveSupport::TestCase
  setup do
    @user = IntegrationTests::Fixtures.alice
    @team = IntegrationTests::Fixtures.create_team('itest-ticket-headlines', members: { @user => TeamRole::DEVELOPER })
  end

  def ticket(title:, description: 'itest headlines body')
    IntegrationTests::Fixtures.ticket(team: @team, user: @user, title:, description:)
  end

  def headlines(q, tickets)
    Search::Tickets::Headlines.new(team: @team, query: Search::Query.new(q, ticket: true)).call(tickets)
  end

  test 'title matches mark the title; body-only matches add a snippet' do
    in_title = ticket(title: 'Quasar launcher', description: 'unrelated body words')
    in_body  = ticket(title: 'Unrelated heading', description: 'quasar alignment procedure')
    result = headlines('quasar', [ in_title, in_body ])
    assert_includes result[in_title.id][:title], '<mark>Quasar</mark>'
    assert_nil result[in_title.id][:snippet], 'no snippet when the body did not match'
    assert_not_includes result[in_body.id][:title], '<mark>'
    assert_includes result[in_body.id][:snippet], '<mark>quasar</mark>'
  end

  test 'marks follow PG stemming' do
    # 'deployment' lexizes to 'deploy'; statement, by contrast, stays whole.
    deployment = ticket(title: 'Deployment readiness', description: 'plain body words')
    statement  = ticket(title: 'Statement of work', description: 'plain body words')
    result = headlines('deployment', [ deployment, statement ])
    assert_includes result[deployment.id][:title], '<mark>Deployment</mark>'
    assert_not_includes result[statement.id][:title], '<mark>', 'PG never lexizes statement to deploy'
  end

  test 'substring queries mark the literal text' do
    in_title = ticket(title: '部署手册', description: 'unrelated body')
    in_body  = ticket(title: '无关标题', description: '线上部署记录的正文内容')
    result = headlines('部署', [ in_title, in_body ])
    assert_includes result[in_title.id][:title], '<mark>部署</mark>'
    assert_nil result[in_title.id][:snippet]
    assert_includes result[in_body.id][:snippet], '<mark>部署</mark>'
  end

  test 'tickets without a snapshot row stay unmarked' do
    orphan = ticket(title: 'Quasar orphan', description: 'body words')
    TicketSearch.where(ticket_id: orphan.id).delete_all
    assert_equal({}, headlines('quasar', [ orphan ]), 'nothing to mark without any snapshot row')

    indexed = ticket(title: 'Quasar indexed', description: 'body words')
    result = headlines('quasar', [ orphan, indexed ])
    assert_equal Search::Tickets::Headlines::UNMARKED, result[orphan.id]
    assert_includes result[indexed.id][:title], '<mark>Quasar</mark>'
  end
end
