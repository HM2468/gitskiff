# frozen_string_literal: true

# A team's override of a system description template (see SystemTemplates).
# Rows exist only for customized templates; resolve through
# TeamTemplates::Resolver, which falls back to the system template.
class TeamTemplate < ActiveRecord::Base
  KIND_TICKET       = 'ticket'
  KIND_PULL_REQUEST = 'pull_request'
  KIND_REPO_WIKI    = 'repo_wiki'
  KIND_KB_DOC       = 'kb_doc'
  KINDS = [ KIND_TICKET, KIND_PULL_REQUEST, KIND_REPO_WIKI, KIND_KB_DOC ].freeze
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
