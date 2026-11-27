# frozen_string_literal: true

# The recycle bin restores an entry where it was, so a recycled WikiEntry
# records the full path it was deleted from ("A / B / Name"). Written when an
# entry is recycled, cleared when it is restored; rows recycled before this
# migration have none and still restore to the root.
class AddDeletedPathToWikiEntries < ActiveRecord::Migration[8.1]
  def change
    add_column :wiki_entries, :deleted_path, :text
  end
end
