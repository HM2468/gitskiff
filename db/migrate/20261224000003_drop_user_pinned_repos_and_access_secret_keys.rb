# frozen_string_literal: true

# Two tables that nothing reads or writes, each the remnant of a feature
# that was never wired:
#
#   - user_pinned_repos — pinned repositories for users. Only the two
#     has_many lines on User and Repo ever named it; no controller, route,
#     service, view, API, seed or test touched it, and no database held a
#     row. The model went with the lines.
#   - access_secret_keys — API authentication secret keys. AccessSecretKey
#     overrode find_by / create! to read and write config/access_secret_key.yml
#     instead, so no query ever reached the table; its one consumer,
#     Auth::RsaService, never had a caller. The model, the service, the
#     AccessSecretKeySettings initializer and the YAML file went with it.
class DropUserPinnedReposAndAccessSecretKeys < ActiveRecord::Migration[8.1]
  def up
    drop_table :user_pinned_repos
    drop_table :access_secret_keys
  end

  def down
    # Recreated as the schema dump listed them (column order, comments, indexes)
    create_table "access_secret_keys", id: :serial, comment: "API authentication secret keys" do |t|
      t.string "app_key", null: false
      t.datetime "created_at", precision: nil
      t.integer "failed_count", default: 0
      t.text "private_key"
      t.text "public_key"
      t.integer "succeed_count", default: 0
      t.datetime "updated_at", precision: nil

      t.index [ "app_key" ], name: "uq_access_key_app_key", unique: true
    end

    create_table "user_pinned_repos", id: :serial, comment: "Pinned repositories for users" do |t|
      t.datetime "created_at", precision: nil
      t.integer "order", null: false
      t.integer "repo_id", null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false

      t.index [ "repo_id", "user_id" ], name: "uq_user_pin_repo_repo_user", unique: true
      t.index [ "user_id", "order" ], name: "idx_user_pin_repo_user_order"
    end
  end
end
