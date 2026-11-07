# Idempotent: every account gets one dedicated MCP OAuth application for AI
# agent connections. New signups go through the User after_create callback;
# this pass covers accounts created before it existed, so it doubles as the
# local-history backfill entry:
#
#   bin/rails db:seed
#   bin/rails runner db/seeds/006_mcp_oauth_applications.rb

puts '==> Seeding MCP OAuth applications...'

existing = OauthApplication.mcp.count
User.find_each { |user| OauthApplication.ensure_mcp_application!(user) }
created  = OauthApplication.mcp.count - existing

puts created.positive? ? "    created #{created} (all accounts now have one)" : '    skipped (all accounts already have one)'
