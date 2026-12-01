-- Fix the ident keys of existing ticket types.
--
-- The first version of the migration 20261201000001 (since corrected) gave a
-- team's copies of the system types suffixed keys (FEA2, QUES2, ISSU2, ...)
-- although a copy replaces the global template in its team's scope
-- (TicketType.for_team) and may take the template's key. This script gives
-- every system copy its template's key and re-syncs the global system rows
-- with the keys the seed defines (db/seeds/002_ticket_data.rb). A database
-- that has not run the migration yet gets the same result from it and does
-- not need this script.
--
-- Idempotent, guarded by NOT EXISTS so the partial unique indexes on
-- (team_id, ident_key) can never be violated. Run it with
--   bin/rails db
--   \i db/scripts/20261201_ticket_type_ident_keys.sql
-- or
--   psql "$DB_URL" -f db/scripts/20261201_ticket_type_ident_keys.sql
--
-- Custom types are listed, never rewritten: a key with a digit may be the
-- user's own choice (Q3) as much as an old auto-suffix (EPIC2). Rename
-- those in the team's ticket settings.

BEGIN;

-- 1. Global system rows take the seed's keys, by type_name
UPDATE ticket_types AS t
SET ident_key = k.ident_key, updated_at = now()
FROM (VALUES
  ('issue', 'ISSUE'),
  ('bug', 'BUG'),
  ('feature', 'FEAT'),
  ('question', 'QUEST'),
  ('chore', 'CHORE'),
  ('repo_issue', 'REPO')
) AS k(type_name, ident_key)
WHERE t.team_id IS NULL
  AND t.is_system
  AND t.type_name = k.type_name
  AND t.ident_key IS DISTINCT FROM k.ident_key
  AND NOT EXISTS (
    SELECT 1 FROM ticket_types x
    WHERE x.id <> t.id AND x.team_id IS NULL AND x.ident_key = k.ident_key
  );

-- 2. A team's system copy takes its global template's key
UPDATE ticket_types AS t
SET ident_key = g.ident_key, updated_at = now()
FROM ticket_types g
WHERE g.team_id IS NULL
  AND g.is_system
  AND g.type_name = t.type_name
  AND t.team_id IS NOT NULL
  AND t.is_system
  AND t.ident_key IS DISTINCT FROM g.ident_key
  AND NOT EXISTS (
    SELECT 1 FROM ticket_types x
    WHERE x.id <> t.id AND x.team_id = t.team_id AND x.ident_key = g.ident_key
  );

-- 3. Review: every key as it is now, and the custom types that carry a digit
SELECT team_id, type_name, ident_key
FROM ticket_types
ORDER BY team_id NULLS FIRST, serial, id;

SELECT team_id, type_name, name, ident_key
FROM ticket_types
WHERE is_system = false AND ident_key ~ '[0-9]'
ORDER BY team_id, id;

COMMIT;
