# frozen_string_literal: true

# Users a comment has already notified as @mentioned. Creating the comment
# fills it; an edit notifies only the mentioned users missing from it and adds
# them, so a re-saved, re-added or repeated mention never notifies twice.
# Only read and written through the comment row itself: no index. No backfill:
# there is no earlier comment data to carry over.
class AddMentionNotifiedUserIdsToComments < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :mention_notified_user_ids, :bigint, array: true, default: [], null: false,
                                                                comment: 'Users already notified as @mentioned'
  end
end
