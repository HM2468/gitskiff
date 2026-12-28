# frozen_string_literal: true

# A team's override of a system description template (see SystemTemplates).
# Rows exist only for customized templates; resolve through
# TeamTemplates::Resolver, which falls back to the system template.
# == Schema Information
#
# Table name: team_templates
#
#  id             :bigint(8)        not null, primary key
#  content        :text             default(""), not null
#  kind           :string           not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  created_by_id  :bigint(8)
#  team_id        :bigint(8)        not null
#  ticket_type_id :bigint(8)
#  updated_by_id  :bigint(8)
#
# Indexes
#
#  idx_team_templates_kind                 (team_id,kind) UNIQUE WHERE (ticket_type_id IS NULL)
#  idx_team_templates_ticket_type          (team_id,ticket_type_id) UNIQUE WHERE (ticket_type_id IS NOT NULL)
#  index_team_templates_on_ticket_type_id  (ticket_type_id)
#
# Foreign Keys
#
#  fk_rails_...  (team_id => teams.id) ON DELETE => cascade
#  fk_rails_...  (ticket_type_id => ticket_types.id) ON DELETE => cascade
#
class TeamTemplate < ActiveRecord::Base
  KIND_TICKET       = 'ticket'
  KIND_PULL_REQUEST = 'pull_request'
  KIND_KB_DOC       = 'kb_doc'
  KINDS = [ KIND_TICKET, KIND_PULL_REQUEST, KIND_KB_DOC ].freeze
  # Kinds addressed by name alone (tickets are addressed by ticket type).
  NAMED_KINDS = (KINDS - [ KIND_TICKET ]).freeze
  MAX_CONTENT_LENGTH = 64.kilobytes

  belongs_to :team
  belongs_to :ticket_type, optional: true
  belongs_to :updated_by, class_name: 'User', optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :content, length: { maximum: MAX_CONTENT_LENGTH }
  validates :ticket_type, presence: true, if: :ticket?
  validates :ticket_type_id, absence: true, unless: :ticket?
  validate  :ticket_type_belongs_to_team

  def ticket? = kind == KIND_TICKET

  private

  def ticket_type_belongs_to_team
    return unless ticket_type && ticket_type.team_id != team_id

    errors.add(:ticket_type, :invalid)
  end
end
