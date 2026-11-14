# frozen_string_literal: true

# One-shot entry point for the demo recording data: every lib/tasks/demo task
# in dependency order. Each task is idempotent, so this is safe to re-run at
# any time — already-present data is reused or skipped:
#
#   bin/rails demo:prepare
#
#   demo:create_pat       PAT for the demo user, raw token -> tmp/pat_<user>
#   demo:create_ssh_key   register the SSH public key (+ ssh -T self-check)
#   demo:import_docs      docs/ into the demo-team knowledge base as Alice,
#                         plus the six documentation-review tickets
#   demo:prepare_tickets  ownership / collaborators / sprint membership of
#                         the eleven demo tickets, 22 comment notifications,
#                         long descriptions for still-short ones
#
# Credentials come first because they only need the database; demo:import_docs
# additionally needs the running app server and Gitaly for Git writes.

namespace :demo do
  desc 'Run every demo data task in order: create_pat, create_ssh_key, import_docs, prepare_tickets (idempotent)'
  task prepare: %w[demo:create_pat demo:create_ssh_key demo:import_docs demo:prepare_tickets]
end
