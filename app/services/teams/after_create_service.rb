# frozen_string_literal: true

class Teams::AfterCreateService < Service::Base
  attr_reader :team_id, :team, :team_owner

  def self.call(team_id)
    new(team_id).call
  end

  def initialize(team_id)
    @team_id = team_id
    @team = Team.find_by(id: team_id)
    @team_owner = @team&.admin_user
  end

  def call
    return unless team

    EventBus.publish(
      'system.team_created',
      actor:    nil,
      subject:  nil,
      metadata: { 'owner_id' => team.owner_id, 'team_id' => team.id }
    )
    create_default_labels
    create_sample_kb_document
    Teams::SetupDefaultsService.new(team).call
  end

  private

  def create_default_labels
    Label::DEFAULT_LABELS.each do |default_label|
      labels = team.labels
      labels.create(default_label) if labels.where(default_label).blank?
    end
  end

  def create_sample_kb_document
    params = { name: I18n.t('knowledge_base.sample_space_name') }
    KnowledgeBases::SpaceService.new(team, team_owner, params).create_sample_document
  end
end
