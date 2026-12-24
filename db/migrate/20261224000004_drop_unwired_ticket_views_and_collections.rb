# frozen_string_literal: true

# Four tables of half-finished features that no page, API or job ever reached:
#
#   - ticket_views, ticket_view_conditions, ticket_view_settings — saved
#     ticket views (TicketView, TicketViewCondition, TicketViewSetting and
#     app/services/ticket_views). No controller, route, view or API ever
#     existed for them; only one integration test called the services
#     directly. The models, the services, Team#all_ticket_views and the
#     Teams::DestroyService cleanup went with the tables, and so did the
#     Tickets::ListService filter that nothing fed (params[:custom_conditions]).
#   - ticket_collections — favorite tickets. Read-only as well: nothing ever
#     wrote a row, and no database held one. Ticket#star_by? and the
#     my-favorite scope of Tickets::ListService were its only readers.
class DropUnwiredTicketViewsAndCollections < ActiveRecord::Migration[8.1]
  def up
    drop_table :ticket_view_conditions
    drop_table :ticket_view_settings
    drop_table :ticket_views
    drop_table :ticket_collections
  end

  def down
    # Recreated as the schema dump listed them (column order, defaults, indexes)
    create_table "ticket_collections", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.integer "ticket_id", default: 0
      t.datetime "updated_at", precision: nil
      t.integer "user_id", default: 0

      t.index [ "ticket_id", "user_id" ], name: "uq_ticket_collect_ticket_user", unique: true
      t.index [ "user_id" ], name: "idx_ticket_collect_user"
    end

    create_table "ticket_views" do |t|
      t.datetime "created_at", null: false
      t.integer "creator_id", null: false
      t.integer "custom_field_id", default: 0
      t.string "display_type"
      t.string "mode"
      t.string "sort_direction"
      t.string "sort_field"
      t.integer "team_id", null: false
      t.string "title", null: false
      t.integer "type_category", default: 0, null: false
      t.datetime "updated_at", null: false
      t.string "visibility", default: "private", null: false

      t.index [ "creator_id" ], name: "idx_ticket_views_creator"
      t.index [ "team_id", "type_category", "visibility" ], name: "idx_ticket_views_team_cat_visibility"
    end

    create_table "ticket_view_conditions" do |t|
      t.string "comparator"
      t.datetime "created_at", null: false
      t.integer "field_id", default: 0
      t.string "field_type", default: ""
      t.string "logic", default: "and", null: false
      t.string "property", null: false
      t.integer "ticket_view_id", null: false
      t.datetime "updated_at", null: false
      t.string "value"

      t.index [ "ticket_view_id", "property", "comparator", "value", "field_id" ], name: "idx_tvc_uniqueness", unique: true
      t.index [ "ticket_view_id" ], name: "idx_ticket_view_cond_view"
    end

    create_table "ticket_view_settings" do |t|
      t.datetime "created_at", null: false
      t.boolean "hidden", default: false, null: false
      t.integer "sort", default: 0, null: false
      t.integer "team_id", null: false
      t.integer "ticket_view_id", null: false
      t.datetime "updated_at", null: false
      t.integer "user_id", null: false

      t.index [ "ticket_view_id" ], name: "idx_ticket_view_setting_view"
      t.index [ "user_id", "team_id" ], name: "idx_ticket_view_setting_user_team"
    end
  end
end
