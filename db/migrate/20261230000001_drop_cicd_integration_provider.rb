# frozen_string_literal: true

# Every CI server gets the same signed trigger webhook, so the integration's
# provider selected nothing.
class DropCicdIntegrationProvider < ActiveRecord::Migration[8.1]
  CONSTRAINT = 'ck_cicd_integrations_provider_not_blank'

  def up
    remove_check_constraint :cicd_integrations, name: CONSTRAINT
    remove_column :cicd_integrations, :provider
  end

  def down
    add_column :cicd_integrations, :provider, :string, limit: 32, null: false, default: 'jenkins'
    add_check_constraint :cicd_integrations, 'provider IS NULL OR btrim(provider::text) <> \'\'::text', name: CONSTRAINT
  end
end
