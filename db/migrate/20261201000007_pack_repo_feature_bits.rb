# frozen_string_literal: true

# Tickets / issues, pull requests and the wiki lose their switches (always
# on): bits 2**3 (pr_enabled), 2**4 (wiki_enabled) and 2**5 (issue_enabled)
# go, and the toggles above them move down to close the gap (2**2 was
# already free):
#
#   2**6 forbid_force_push          -> 2**2
#   2**7 readonly_enabled           -> 2**3
#   2**8 web_edit_enabled           -> 2**4
#   2**9 commit_ticket_link_enabled -> 2**5
#   2**10 outdate_pr_rereview       -> 2**6
#
# squash (2**0) and rebase (2**1) stay. The column default follows
# (squash + rebase + web_edit: 315 -> 19).
class PackRepoFeatureBits < ActiveRecord::Migration[8.1]
  def up
    execute 'UPDATE repos SET bits = (bits & 3) | ((bits >> 4) & 124)'
    change_column_default :repos, :bits, from: 315, to: 19
  end

  # Restores the old layout with the three removed features switched on
  def down
    execute 'UPDATE repos SET bits = (bits & 3) | 56 | ((bits & 124) << 4)'
    change_column_default :repos, :bits, from: 19, to: 315
  end
end
