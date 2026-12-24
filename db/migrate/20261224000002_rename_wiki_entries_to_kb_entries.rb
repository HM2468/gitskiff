# frozen_string_literal: true

# WikiEntry → KbEntry and WikiEntryPermission → KbEntryPermission: the two
# models of the team knowledge base are named after the feature, and the
# tables follow — wiki_entries → kb_entries, wiki_entry_permissions →
# kb_entry_permissions — together with the indexes that carried the old name.
# Every *_type column that stores the class name of an entry (the comments,
# attachments, operate logs and events pointing at one) is rewritten to the
# new name so the polymorphic associations of the existing rows keep
# resolving. entry_type ('Document' / 'Folder' / 'AttachFile') and the team
# `wiki` permission bits are not affected.
class RenameWikiEntriesToKbEntries < ActiveRecord::Migration[8.1]
  # table => the column that stores an entry's class name
  ENTRY_TYPE_COLUMNS = {
    attach_files: :attachable_type,
    comments:     :target_type,
    events:       :target_type,
    operate_logs: :target_type
  }.freeze

  def up
    rename_table :wiki_entry_permissions, :kb_entry_permissions
    rename_table :wiki_entries, :kb_entries

    rename_index :kb_entries, :idx_wiki_entry_entry_type_tid, :idx_kb_entry_entry_type_tid
    rename_index :kb_entries, :idx_wiki_entry_team_entry_type_tid, :idx_kb_entry_team_entry_type_tid
    rename_index :kb_entry_permissions, :idx_wiki_perm_entry_id_ttype_tid, :idx_kb_perm_entry_id_ttype_tid
    rename_index :kb_entry_permissions, :idx_wiki_perm_team_entry_id, :idx_kb_perm_team_entry_id
    rename_index :kb_entry_permissions, :idx_wiki_perm_ttype_tid, :idx_kb_perm_ttype_tid

    change_column_comment :kb_entry_permissions, :entry_id, from: 'FK -> wiki_entries', to: 'FK -> kb_entries'
    # The document type replaced WikiSpace long ago; the comment never followed
    change_column_comment :kb_entries, :entry_type,
                          from: "polymorphic type: 'WikiSpace' | 'Folder' | 'AttachFile'",
                          to:   "polymorphic type: 'Document' | 'Folder' | 'AttachFile'"

    say_with_time("retyping stored entries 'WikiEntry' as 'KbEntry'") { rewrite_entry_types('WikiEntry', 'KbEntry') }
  end

  def down
    say_with_time("retyping stored entries 'KbEntry' as 'WikiEntry'") { rewrite_entry_types('KbEntry', 'WikiEntry') }

    change_column_comment :kb_entries, :entry_type,
                          from: "polymorphic type: 'Document' | 'Folder' | 'AttachFile'",
                          to:   "polymorphic type: 'WikiSpace' | 'Folder' | 'AttachFile'"
    change_column_comment :kb_entry_permissions, :entry_id, from: 'FK -> kb_entries', to: 'FK -> wiki_entries'

    rename_index :kb_entry_permissions, :idx_kb_perm_ttype_tid, :idx_wiki_perm_ttype_tid
    rename_index :kb_entry_permissions, :idx_kb_perm_team_entry_id, :idx_wiki_perm_team_entry_id
    rename_index :kb_entry_permissions, :idx_kb_perm_entry_id_ttype_tid, :idx_wiki_perm_entry_id_ttype_tid
    rename_index :kb_entries, :idx_kb_entry_team_entry_type_tid, :idx_wiki_entry_team_entry_type_tid
    rename_index :kb_entries, :idx_kb_entry_entry_type_tid, :idx_wiki_entry_entry_type_tid

    rename_table :kb_entries, :wiki_entries
    rename_table :kb_entry_permissions, :wiki_entry_permissions
  end

  private

  def rewrite_entry_types(from, to)
    ENTRY_TYPE_COLUMNS.each do |table, column|
      execute <<~SQL
        UPDATE #{table} SET #{column} = '#{to}' WHERE #{column} = '#{from}'
      SQL
    end
  end
end
