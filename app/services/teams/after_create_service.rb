# frozen_string_literal: true

class Teams::AfterCreateService < Service::Base
  attr_reader :team_id, :team, :team_owner

  def self.call(team_id)
    new(team_id).call
  end

  def initialize(team_id)
    @team_id = team_id
    @team = Team.find(team_id)
    @team_owner = @team.admin_user
  end

  def call
    Dispatcher::Mailer.new_team(team).deliver_later
    create_default_labels
    create_demo_wiki
    Teams::SetupDefaultsService.new(team).call
  end

  private

  def create_default_labels
    Label::DEFAULT_LABEL.values.each do |default_label|
      labels = team.labels
      labels.create(default_label) if labels.where(default_label).blank?
    end
  end

  def create_demo_wiki
    KnowledgeBases::SpaceService.new(team, team_owner, {}).create_sample_space('Team')
  end
end
