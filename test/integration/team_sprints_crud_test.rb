# frozen_string_literal: true

require 'test_helper'

class TeamSprintsCrudTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup do
    ensure_owner_membership!(team, user)
    sign_in user
  end

  test 'renders the sprint list and new form' do
    get "/#{team.path}/dashboard/sprints"
    assert_response :success
    assert_select "a[href='/#{team.path}/sprints/new']"

    get "/#{team.path}/sprints/new"
    assert_response :success
    assert_select "form[action='/#{team.path}/sprints'][method='post']"
    assert_select "[data-controller='select-option'][data-select-option-field-value='status']" do
      assert_select "[data-controller='dropdown']"
      assert_select "input[type='hidden'][name='sprint[status]'][value='planned']"
    end
  end

  test 'creates, shows and updates a sprint' do
    assert_difference -> { team.sprints.count }, 1 do
      post "/#{team.path}/sprints", params: {
        sprint: {
          title: "Sprint #{SecureRandom.hex(4)}",
          description: 'First iteration',
          start_date: '2026-09-01',
          end_date: '2026-09-14',
          status: 'active'
        }
      }
    end

    sprint = team.sprints.order(:id).last
    assert_redirected_to "/#{team.path}/sprints/#{sprint.id}"
    assert sprint.started_at.present?

    get "/#{team.path}/sprints/#{sprint.id}"
    assert_response :success
    assert_select 'h1', text: sprint.title

    patch "/#{team.path}/sprints/#{sprint.id}", params: {
      sprint: { title: "#{sprint.title} updated", status: 'completed' }
    }
    assert_redirected_to "/#{team.path}/sprints/#{sprint.id}"
    assert sprint.reload.completed_at.present?
  end

  test 'deletes a sprint and returns its tickets to the backlog' do
    sprint = team.sprints.create!(title: "Disposable #{SecureRandom.hex(4)}")
    ticket = create_ticket!(team:, user:, title: 'Sprint ticket')
    ticket.update!(sprint:)

    assert_difference -> { team.sprints.count }, -1 do
      delete "/#{team.path}/sprints/#{sprint.id}"
    end

    assert_redirected_to "/#{team.path}/dashboard/sprints"
    assert_nil ticket.reload.sprint_id
  end
end
