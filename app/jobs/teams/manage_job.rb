# frozen_string_literal: true

class Teams::ManageJob < ApplicationJob
  queue_as :team
  sidekiq_options retry: 3

  def perform(action, *arg)
    send(action, action, *arg)
  end

  private

  def after_create_team(action, *arg)
    team_id = arg[0]
    Teams::AfterCreateService.call(team_id)
  end
end
