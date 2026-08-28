module Ident
  extend ActiveSupport::Concern

  # Fixed-length, uppercase-letters-and-digits ident, unique within the
  # owning team (team_id 0 counts as its own bucket — those tickets aren't
  # team-scoped, but still shouldn't collide with each other). Different
  # teams can freely reuse the same ident. The first character is the
  # owning ticket type's ident_prefix, so idents are recognizable by type
  # at a glance; the remaining characters are random.
  IDENT_LENGTH = 6
  IDENT_CHARS = ('A'..'Z').to_a + ('0'..'9').to_a

  included do
    after_create :generate_ident
  end

  def generate_ident
    prefix = ticket_type&.ident_prefix
    ident = nil
    loop do
      ident = "#{prefix}#{Array.new(IDENT_LENGTH - 1) { IDENT_CHARS.sample }.join}"
      break unless self.class.where(team_id: team_id, ident: ident).exists?
    end
    self.update_column(:ident, ident)
  end
end
