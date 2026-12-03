# frozen_string_literal: true

require 'test_helper'

# Sprint CRUD through the team web UI, on the seeded demo team of
# db/seeds/test.rb, driven by its owner (demo-alice — see
# docs/integration_test_plan.md §3).
class TeamSprintsCrudTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = IntegrationTests::Fixtures.alice
  def team = IntegrationTests::Fixtures.demo_team

  setup { sign_in user }

  test 'renders the sprint list and the new-sprint dialog' do
    get "/#{team.path}/home/sprints"
    assert_response :success
    # The new-sprint entry is a modal button, not a link
    assert_select "button[data-action='click->modal#open']"
    assert_select "form[action='/#{team.path}/sprints']"

    get "/#{team.path}/sprints/new"
    assert_response :success
    assert_select "form[action='/#{team.path}/sprints'][method='post']" do
      # The form carries title / description / date range only — status is
      # driven by the lifecycle endpoints (start / complete / reopen), never
      # submitted here.
      assert_select "input[name='sprint[title]']"
      assert_select "input[name='sprint[start_date]']"
      assert_select "input[name='sprint[end_date]']"
      assert_select "input[name='sprint[status]']", false
    end
  end

  test 'creates, shows, starts, updates and completes a sprint' do
    assert_difference -> { team.sprints.count }, 1 do
      post "/#{team.path}/sprints", params: {
        sprint: {
          title: "Sprint #{SecureRandom.hex(4)}",
          description: 'First iteration',
          start_date: '2026-09-01',
          end_date: '2026-09-14',
          status: 'planned'
        }
      }
    end

    sprint = team.sprints.order(:id).last
    assert_redirected_to "/#{team.path}/sprints/#{sprint.id}"
    assert_nil sprint.started_at, 'a planned sprint has no started_at yet'

    # The dashboard no longer deep-links into a sprint show page; the list
    # cards link into it through a stretched link covering the whole card.
    get "/#{team.path}/home"
    assert_response :success
    assert_select "a[href='/#{team.path}/sprints/#{sprint.id}']", 0
    get "/#{team.path}/home/sprints"
    assert_response :success
    assert_select "a.after\\:inset-0[href='/#{team.path}/sprints/#{sprint.id}']"

    # started_at / completed_at are stamped by the aasm transitions, driven
    # by the dedicated lifecycle endpoints — not by PATCHing the status.
    post "/#{team.path}/sprints/#{sprint.id}/start"
    assert_redirected_to "/#{team.path}/home/sprints"
    assert sprint.reload.started_at.present?

    get "/#{team.path}/sprints/#{sprint.id}"
    assert_response :success
    assert_select 'h1', text: sprint.title
    # The active sprint's lifecycle actions are visible buttons in the
    # page header — Complete opens the rollover dialog directly
    assert_select "button[data-action='click->modal#open']"
    # Editing happens inline on this page — the standalone edit page is gone
    assert_select "a[href='/#{team.path}/sprints/#{sprint.id}/edit']", 0
    assert_select "[data-sprint-edit-target='descriptionView']"
    assert_select "[data-sprint-edit-target='descriptionEdit'] textarea[name='sprint[description]']"
    # Plan dates are immediate-save picker slots: shared datepicker in
    # display mode, one slot per date, wired to sprint-edit#dateChanged.
    # The calendar icon is the picker trigger; the date text is not.
    assert_select "input[name='sprint[start_date]'][data-datepicker-target='input']"
    assert_select "input[name='sprint[end_date]'][data-datepicker-target='input']"
    assert_select "button[data-datepicker-target='trigger']", 2
    assert_select "[data-action='datepicker:date-change->sprint-edit#dateChanged']", 2

    # Sprint rows offer "remove from sprint", never a delete: the row
    # action posts to the planning move endpoint with a blank sprint_id
    ticket = IntegrationTests::Fixtures.ticket(team:, user:, title: 'Row action ticket')
    ticket.update!(sprint:)
    get "/#{team.path}/sprints/#{sprint.id}"
    assert_response :success
    assert_select "form[action='/#{team.path}/sprints/move_tickets']"

    patch "/#{team.path}/sprints/move_tickets", params: { ticket_ids: [ticket.id], sprint_id: '' }
    assert_redirected_to "/#{team.path}/home/sprints"
    assert_nil ticket.reload.sprint_id

    # The inline editors save via JSON PATCH (fetch from the sprint-edit
    # controller); the reply carries the flash message. Dates save one
    # field at a time — picking a date in the picker PATCHes it at once.
    patch "/#{team.path}/sprints/#{sprint.id}",
          params: { sprint: { description: 'Inline edited' } }, as: :json
    assert_response :success
    assert_equal 'Inline edited', sprint.reload.description

    patch "/#{team.path}/sprints/#{sprint.id}",
          params: { sprint: { end_date: '2026-10-15' } }, as: :json
    assert_response :success
    assert_equal Date.new(2026, 10, 15), sprint.reload.end_date

    # HTML PATCH still works as a fallback and redirects back to the sprint
    patch "/#{team.path}/sprints/#{sprint.id}", params: {
      sprint: { title: "#{sprint.title} updated" }
    }
    assert_redirected_to "/#{team.path}/sprints/#{sprint.id}"

    post "/#{team.path}/sprints/#{sprint.id}/complete"
    assert_redirected_to "/#{team.path}/home/sprints"
    assert sprint.reload.completed_at.present?
  end

  test 'starts and reopens a sprint while another one is active' do
    running = team.sprints.create!(title: "Running #{SecureRandom.hex(4)}", end_date: Date.new(2032, 2, 20))
    running.start!
    planned  = team.sprints.create!(title: "Planned #{SecureRandom.hex(4)}", end_date: Date.new(2032, 2, 10))
    finished = team.sprints.create!(title: "Finished #{SecureRandom.hex(4)}", end_date: Date.new(2032, 2, 15))
    finished.start!
    finished.complete!

    # Both lifecycle actions are reachable from the list: Start is a card
    # button on planned sprints, Reopen a card-menu item on completed ones
    get "/#{team.path}/home/sprints"
    assert_response :success
    assert_select "form[action='/#{team.path}/sprints/#{planned.id}/start']"
    assert_select "form[action='/#{team.path}/sprints/#{finished.id}/reopen']"

    post "/#{team.path}/sprints/#{planned.id}/start"
    assert_redirected_to "/#{team.path}/home/sprints"
    assert planned.reload.active?

    post "/#{team.path}/sprints/#{finished.id}/reopen"
    assert_redirected_to "/#{team.path}/home/sprints"
    assert finished.reload.active?
    assert_nil finished.completed_at

    assert running.reload.active?, 'the sprint that was already active is untouched'

    # The sprint board can select either of the concurrently active sprints.
    get "/#{team.path}/home/sprint_tickets", params: { sprint_id: planned.id }
    assert_response :success
    assert_select 'input[name="sprint_id"]', value: planned.id.to_s
  end

  test 'deletes a sprint and returns its tickets to the backlog' do
    sprint = team.sprints.create!(title: "Disposable #{SecureRandom.hex(4)}")
    ticket = IntegrationTests::Fixtures.ticket(team:, user:, title: 'Sprint ticket')
    ticket.update!(sprint:)

    assert_difference -> { team.sprints.count }, -1 do
      delete "/#{team.path}/sprints/#{sprint.id}"
    end

    assert_redirected_to "/#{team.path}/home/sprints"
    assert_nil ticket.reload.sprint_id
  end

  test 'end date changes cascade to sprint tickets; removal keeps their due dates' do
    sprint = team.sprints.create!(title: "Cascade #{SecureRandom.hex(4)}",
                                  start_date: '2032-01-05', end_date: '2032-01-18')
    ticket = IntegrationTests::Fixtures.ticket(team:, user:, title: 'Cascade ticket')
    ticket.update!(sprint:)
    assert_equal Date.new(2032, 1, 18), ticket.reload.field_value_for('cf_deadline').value_dt.to_date

    # a new end date re-syncs every sprint ticket's managed due date
    patch "/#{team.path}/sprints/#{sprint.id}", params: { sprint: { end_date: '2032-02-28' } }, as: :json
    assert_response :success
    assert_equal Date.new(2032, 2, 28), ticket.reload.field_value_for('cf_deadline').value_dt.to_date

    # clearing the end date leaves the synced due date in place
    patch "/#{team.path}/sprints/#{sprint.id}", params: { sprint: { end_date: nil } }, as: :json
    assert_response :success
    assert_nil sprint.reload.end_date
    assert_equal Date.new(2032, 2, 28), ticket.reload.field_value_for('cf_deadline').value_dt.to_date

    # leaving the sprint keeps the due date (manual edits open up again)
    patch "/#{team.path}/sprints/move_tickets", params: { ticket_ids: [ticket.id], sprint_id: '' }
    assert_redirected_to "/#{team.path}/home/sprints"
    assert_nil ticket.reload.sprint_id
    assert_equal Date.new(2032, 2, 28), ticket.reload.field_value_for('cf_deadline').value_dt.to_date
  end
end
