# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_priority_sets
#
#  id         :bigint(8)        not null, primary key
#  is_system  :boolean          default(FALSE), not null
#  name       :string           not null
#  preset_key :string           default("custom"), not null
#  serial     :integer          default(0), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  team_id    :integer
#
# Indexes
#
#  idx_tps_system_key  (preset_key) UNIQUE WHERE (team_id IS NULL)
#  idx_tps_team        (team_id)
#  idx_tps_team_name   (team_id,name) UNIQUE WHERE (team_id IS NOT NULL)
#
class TicketPrioritySet < ActiveRecord::Base
  SYSTEM_KEYS = %w[severity p_level urgency].freeze
  CUSTOM_KEY = 'custom'

  belongs_to :team, optional: true
  has_many :ticket_priorities, -> { order(:level) }, dependent: :destroy

  validates :name, presence: true
  validates :preset_key, presence: true
  validates :preset_key, inclusion: { in: SYSTEM_KEYS + [CUSTOM_KEY] }, if: :is_system?
  validates :name, uniqueness: { scope: :team_id }, if: -> { team_id.present? }
  validates :preset_key, uniqueness: true, if: -> { team_id.blank? }

  scope :system, -> { where(team_id: nil, is_system: true).order(:serial, :id) }
  scope :custom, -> { where(is_system: false).where.not(team_id: nil).order(:serial, :id) }

  before_destroy :guard_system

  def system?
    is_system?
  end

  def custom?
    !is_system?
  end

  private

  def guard_system
    throw(:abort) if is_system?
  end
end
