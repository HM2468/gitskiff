# frozen_string_literal: true

# Repository wikis were removed and with them the `wiki` token scope: it is
# no longer in PersonalAccessToken::RESOURCES, the Doorkeeper scope list or
# the MCP tool catalog, so it protects nothing. Tokens, grants and
# applications granted before that keep the string in their scope column,
# where it is inert (the scope checks and the token pages read the known
# resources only); this strips it so the token lists stop showing a dead
# scope. No schema change; a rollback does not restore the scope.
class RemoveWikiTokenScopes < ActiveRecord::Migration[8.1]
  def up
    # personal_access_tokens.scopes is a text[]; the Doorkeeper tables keep
    # a space-separated string
    execute <<~'SQL'
      UPDATE personal_access_tokens
      SET scopes = ARRAY(SELECT s FROM unnest(scopes) AS s WHERE s NOT LIKE 'wiki:%')
      WHERE scopes && ARRAY['wiki:read', 'wiki:write']::text[]
    SQL

    %w[oauth_applications oauth_access_tokens oauth_access_grants].each do |table|
      execute <<~SQL
        UPDATE #{table}
        SET scopes = btrim(regexp_replace(scopes, '\\mwiki:(read|write)\\M\\s*', '', 'g'))
        WHERE scopes ~ '\\mwiki:(read|write)\\M'
      SQL
    end
  end

  def down
    # The scope no longer exists, so there is nothing to restore
  end
end
