# frozen_string_literal: true

# Jira-style ticket idents: "<key>-<number>" (ISSUE-123). The key is the
# owning ticket type's ident_key, unique within a team; the number is the
# ticket's ident_iid, counted per type within one team — within one
# repository for repo issues (repo_id > 0). Nothing is stored for the ident
# itself, so changing a type's key relabels every one of its tickets at
# once. The DB has a partial unique index per counting scope
# (idx_tickets_*_type_ident_iid); allocation serializes on an advisory lock
# so concurrent creates never collide.
module Ident
  extend ActiveSupport::Concern

  included do
    before_create :assign_ident_iid
  end

  class_methods do
    # [key, number] of a well-formed ident ("ISSUE-123", case-insensitive,
    # a leading "#" is tolerated), nil otherwise
    def parse_ident(ident)
      match = ident.to_s.strip.delete_prefix('#').upcase.match(Gitskiff::Regex::TICKET_IDENT_PATTERN)
      match && [ match[:key], match[:number].to_i ]
    end

    # INNER JOIN of the owning type as ident_types: the key half of the
    # ident lives there (ticket_types.ident_key), the number on the ticket
    def joins_ident
      joins('JOIN ticket_types ident_types ON ident_types.id = tickets.field_set_id')
    end

    # The tickets of this relation whose computed ident is one of +idents+;
    # malformed entries are ignored. The (key, number) pairs are matched in
    # SQL through the owning types, so the result stays a chainable relation.
    def where_idents(idents)
      pairs = Array(idents).filter_map { |ident| parse_ident(ident) }.uniq
      return none if pairs.empty?

      values = pairs.map { |key, number| "(#{connection.quote(key)}, #{connection.quote(number)})" }
      joins_ident.where("(ident_types.ident_key, tickets.ident_iid) IN (VALUES #{values.join(', ')})")
    end

    def where_ident(ident)
      where_idents([ ident ])
    end

    def find_by_ident(ident)
      where_ident(ident).first
    end

    # The ticket of this relation an ident names exactly within +team+
    # ("ISSUE-12", any case, "#" tolerated). An ident is unique within a
    # team: its key names one of the team's ticket types
    # (idx_ticket_types_team_ident_key), its number one ticket of that type
    # in the team. Without a team — the issues of a personal repository,
    # numbered per repository — the key names a global type and the
    # caller's relation is the repository's. Anything that is not a full
    # ident, or a key the team has no type for, matches nothing.
    def exact_ident_search(text, team:)
      key, number = parse_ident(text)
      return none unless key

      team_id = team&.id.to_i
      type_id = TicketType.where(team_id: (team_id if team_id.positive?), ident_key: key).pick(:id)
      return none unless type_id

      scope = where(field_set_id: type_id, ident_iid: number)
      team_id.positive? ? scope.where(team_id:) : scope
    end

    # Next number of a counting scope ({ team_id: } or { repo_id: }) and type.
    # MAX + 1 under a transaction-scoped advisory lock on the scope: every
    # create of the same scope takes the lock, so two of them never read the
    # same maximum. Deleted tickets keep their number (the maximum includes
    # them); a permanently deleted top ticket frees its number.
    def next_ident_iid(scope, field_set_id)
      lock_key = Zlib.crc32("ticket-ident:#{scope.map { |name, value| "#{name}=#{value}" }.join(',')}:#{field_set_id}")
      connection.execute("SELECT pg_advisory_xact_lock(#{lock_key})")
      unscoped.where(scope).where(field_set_id:).maximum(:ident_iid).to_i + 1
    end
  end

  # nil until the ticket is numbered (unsaved records)
  def ident
    return if ident_iid.blank?

    "#{ticket_type&.ident_key}-#{ident_iid}"
  end

  def to_param
    ident
  end

  private

  def assign_ident_iid
    return if ident_iid.present?

    self.ident_iid = self.class.next_ident_iid(ident_iid_scope, field_set_id)
  end

  # Repo issues are counted per repository, team tickets per team
  def ident_iid_scope
    repo_id.to_i.positive? ? { repo_id: } : { team_id: }
  end
end
