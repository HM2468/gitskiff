# frozen_string_literal: true

class Team::ManageJob < ApplicationJob
  queue_as :team
  sidekiq_options retry: 3

  def perform(action, *arg)
    send(action, action, *arg)
  end

  private

  def check_warning(action, *arg)
    Teams::Admin::SecurityService.send(action, *arg)
  end

  def send_promotion(action, *arg)
  end

  def send_payment_urge(action, *arg)
  end

  def after_create_team(action, *arg)
    team_id = arg[0]
    Teams::AfterCreateService.call(team_id)
  end
end
