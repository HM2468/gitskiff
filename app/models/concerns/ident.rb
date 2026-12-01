# frozen_string_literal: true

# Jira-style ticket idents: "<key>-<number>" (ISSUE-123). The key is the
# owning ticket type's ident_key, unique among the types of a team; the
# number is the ticket's ident_iid, counted per type within the team — the
# issues of a team repository included, so an ident is unique within its
# team. Personal-repository issues (team_id 0) are counted per repository.
# Nothing is stored for the ident itself, so changing a type's key relabels
# every one of its tickets at once. The DB has a partial unique index per
# counting scope (idx_tickets_team_type_ident_iid /
# idx_tickets_repo_type_ident_iid); numbers come from a per-scope counter
# (ticket_ident_counters) that only grows, so no number is ever reused.
module Ident
  extend ActiveSupport::Concern

  included do
    before_create :assign_ident_iid
    before_update :assign_ident_iid, if: :will_save_change_to_field_set_id?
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

    # The ticket of this relation that +ident+ ("ISSUE-12", any case, "#"
    # tolerated) names in +team+, the one scope where an ident is unique:
    # the key picks the team's ticket type (TicketType.for_team — the
    # team's own types and the system templates it uses — keeps keys
    # unique), the number that type's ticket in the team. A malformed ident
    # or a key the team has no type for matches nothing. Personal-repository
    # issues have no team; look them up on repo.issues with where_ident.
    def where_team_ident(team, ident)
      key, number = parse_ident(ident)
      type_id = key && TicketType.for_team(team).where(ident_key: key).pick(:id)
      return none unless type_id

      where(team_id: team.id, field_set_id: type_id, ident_iid: number)
    end

    def find_by_team_ident(team, ident)
      where_team_ident(team, ident).first
    end

    # Next number of a counting scope ({ team_id: } or { repo_id: }) and type,
    # from its ticket_ident_counters row: one atomic upsert, so concurrent
    # creates serialize on the row and never share a number. The counter
    # only grows — a permanently deleted ticket never frees its number — and
    # never falls behind a number written directly (insert_all, a renumbering
    # migration): it continues from the larger of itself and the scope's
    # current maximum.
    def next_ident_iid(scope, field_set_id)
      scope_type, scope_id = scope.first
      maximum = unscoped.where(scope).where(field_set_id:).maximum(:ident_iid).to_i
      connection.select_value(sanitize_sql_array([ <<~SQL, scope_type.to_s.delete_suffix('_id'), scope_id.to_i, field_set_id.to_i, maximum + 1 ]))
        INSERT INTO ticket_ident_counters (scope_type, scope_id, field_set_id, last_iid, created_at, updated_at)
        VALUES (?, ?, ?, ?, NOW(), NOW())
        ON CONFLICT (scope_type, scope_id, field_set_id)
        DO UPDATE SET last_iid = GREATEST(ticket_ident_counters.last_iid, EXCLUDED.last_iid - 1) + 1, updated_at = NOW()
        RETURNING last_iid
      SQL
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

  # A new ticket takes the next number of its type; so does a ticket that
  # changes type, since its old number is unique only within the old type
  # (ISSUE-3 becomes BUG-8, never a duplicate BUG-3).
  def assign_ident_iid
    return if new_record? && ident_iid.present?

    self.ident_iid = self.class.next_ident_iid(ident_iid_scope, field_set_id)
  end

  # Team tickets — bound to a repository or not — are counted per team,
  # personal-repository issues per repository
  def ident_iid_scope
    team_id.to_i.positive? ? { team_id: } : { repo_id: }
  end
end
