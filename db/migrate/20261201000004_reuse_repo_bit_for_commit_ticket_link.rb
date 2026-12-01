# frozen_string_literal: true

# Bit 2**9 of repos.bits was pr_close_issue_enabled ("Auto-close Issues via
# PR"), which only preset the close-linked-tickets box of the new pull
# request form. It now holds commit_ticket_link_enabled (link a pushed
# commit to the "[ISSUE-12] …" ticket its message opens with), which is
# off by default: the bit is cleared on every repository and dropped from
# the column default (827 → 315).
class ReuseRepoBitForCommitTicketLink < ActiveRecord::Migration[8.1]
  BIT = 2**9

  def up
    execute "UPDATE repos SET bits = bits & ~#{BIT} WHERE bits & #{BIT} <> 0"
    change_column_default :repos, :bits, from: 827, to: 315
  end

  def down
    change_column_default :repos, :bits, from: 315, to: 827
  end
end
