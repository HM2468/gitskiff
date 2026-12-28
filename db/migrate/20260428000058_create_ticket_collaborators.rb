# frozen_string_literal: true

class CreateTicketCollaborators < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_collaborators", id: :serial, comment: "Issue collaborators" do |t|
      t.datetime "created_at", precision: nil
      t.integer "ticket_id", null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "ticket_id", "user_id" ], name: "uq_ticket_collab_ticket_user", unique: true
      t.index [ "user_id" ], name: "idx_ticket_collab_user"
    end
  end
end
