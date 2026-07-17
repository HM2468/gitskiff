# Null Object representing a non-existent team (team_id = 0).
# Returned by the NullableTeam concern instead of nil, so callers never
# need to guard against nil when team_id is 0 (system defaults / unowned resources).
class NullTeam
  include ActiveModel::Model

  INSTANCE = new.tap(&:freeze)

  def id           = 0
  def to_param     = nil
  def persisted?   = false
  def present?     = false
  def blank?       = true
  def nil?         = false
  def name         = ''
  def path         = ''
  def title        = ''
  def type         = 'Team'
  def team_id      = 0

  def users        = User.none
  def members      = TeamMember.none
  def member_ids   = []
  def repo_ids     = []
  def labels       = Label.none
  def ticket_types = TicketFieldSet.where(team_id: nil)
  def kanbans      = Kanban.none

  def is_a?(klass)
    klass == NullTeam || klass == Object
  end

  def kind_of?(klass)
    is_a?(klass)
  end

  def instance_of?(klass)
    klass == NullTeam
  end

  def ==(other)
    other.is_a?(NullTeam) || (other.respond_to?(:id) && other.id == 0)
  end

  def inspect
    '#<NullTeam id=0>'
  end

  def to_s
    ''
  end

  # Absorb any remaining method calls without raising NoMethodError.
  def method_missing(_method, *, &)
    nil
  end

  def respond_to_missing?(_method, _include_private = false)
    true
  end
end
