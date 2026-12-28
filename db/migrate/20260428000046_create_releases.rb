# frozen_string_literal: true

class CreateReleases < ActiveRecord::Migration[8.1]
  def change
    create_table "releases", id: :serial, comment: "Releases" do |t|
      t.integer "author_id", null: false
      t.datetime "created_at", precision: nil
      t.text "description", null: false
      t.string "ref"
      t.string "release_type", default: "normal", null: false
      t.integer "repo_id", null: false
      t.string "tag_version", null: false
      t.integer "tar_gz_attach_file_id"
      t.string "title", null: false
      t.datetime "updated_at", precision: nil
      t.integer "zip_attach_file_id"
      t.index [ "author_id" ], name: "idx_releases_author"
      t.index [ "repo_id" ], name: "idx_releases_repo"
    end
  end
end
