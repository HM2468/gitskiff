# frozen_string_literal: true

# CI/CD slice S5 (docs/design/cicd_design.md 5.6): status_check_rules becomes
# { "version": 2, "required_checks": [<job>/<check>, ...] }. Every row is
# rewritten, since JsonbFields rejects the v7 keys (findings, metrics, ...)
# on the next save. The names come from v7's required_checks[].check_key and
# the legacy required_status_check_contexts list, keeping only valid,
# distinct full check names; required_status_check_contexts is no longer
# read afterwards. `down` restores an empty v1 object (no data).
class ConvertStatusCheckRulesToV2 < ActiveRecord::Migration[8.1]
  CHECK_NAME = '^[a-z0-9][a-z0-9_.-]{0,63}/[a-z0-9][a-z0-9_.-]{0,63}$'

  def up
    execute <<~SQL
      UPDATE branch_protection_policies policy
      SET status_check_rules = jsonb_build_object('version', 2, 'required_checks', COALESCE((
        SELECT jsonb_agg(DISTINCT name)
        FROM (
          SELECT jsonb_array_elements_text(policy.required_status_check_contexts) AS name
          UNION ALL
          SELECT rule ->> 'check_key'
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(policy.status_check_rules -> 'required_checks') = 'array'
                                         THEN policy.status_check_rules -> 'required_checks' ELSE '[]'::jsonb END) rule
          WHERE jsonb_typeof(rule) = 'object'
        ) names
        WHERE name ~ '#{CHECK_NAME}'
      ), '[]'::jsonb))
    SQL
  end

  def down
    execute "UPDATE branch_protection_policies SET status_check_rules = '{}'::jsonb"
  end
end
