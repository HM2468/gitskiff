# frozen_string_literal: true

class Teams::AfterCreateService < ApplicationService
  attr_reader :team_id, :team, :team_owner

  def self.call(team_id)
    new(team_id).execute
  end

  def initialize(team_id)
    @team_id = team_id
    @team = Team.find(team_id)
    @team_owner = @team.admin_user
  end

  def execute
    Notify.delay.new_team(team)
    create_default_labels
    create_demo_wiki
  end

  private

  def create_default_labels
    Label::DEFAULT_LABEL.values.each do |default_label|
      labels = team.labels
      labels.create(default_label) if labels.where(default_label).blank?
    end
  end

  def create_demo_wiki
    team_doc_params = {
      name: '[Sample Data] Document Hub guide, sharing work knowledge, protecting important file security with configurable permissions',
      path: 'shiliwendang_1',
      creator_id: team_owner.id,
      auth: DocNode::WRITE_AND_NO_AUTH
    }
    Wikis::DocsService.new(team, team_owner, team_doc_params).create_sample_doc
  end
end
