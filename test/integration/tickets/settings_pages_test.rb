# frozen_string_literal: true

require_relative '../../test_helper'

# The team ticket settings pages (types, state sets, priority sets) driven
# through their Web controllers. administrator owns the team; bob is a plain
# member without any settings scope.
class TicketSettingsPagesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-ticket-settings', members: { bob => TeamRole::MEMBER })
  end

  def settings = "/#{team.path}/settings"

  def state_rows(prefix)
    TicketAttributes::STATE_PHASES.each_with_index.to_h do |phase, index|
      [ index.to_s, { title: "#{prefix} #{phase}", phase:, color: '#8C92A4', icon: 'state-open' } ]
    end
  end

  def priority_rows(*names)
    names.each_with_index.to_h { |name, index| [ index.to_s, { name:, color: '#336699' } ] }
  end

  # --- ticket types ------------------------------------------------------------

  def test_custom_ticket_type_lifecycle
    sign_in administrator
    get "#{settings}/ticket_type"
    assert_response :success

    name = "itest type #{SecureRandom.hex(3)}"
    post "#{settings}/ticket_type", params: {
      type_name: name, color: '#123456', fields: { '0' => { name: 'itest estimate', value_type: 'number' } }
    }, as: :json
    assert_response :success
    type = team.ticket_types.find_by!(name:)
    refute type.is_system?
    assert_equal %w[cf_title cf_description], type.ticket_fields.where(is_system: true).order(:sort).pluck(:field_key)
    assert_equal [ 'itest estimate' ], type.ticket_fields.where(is_system: false).pluck(:name)

    post "#{settings}/ticket_type", params: { type_name: name }, as: :json
    assert_response :unprocessable_entity, 'type names are unique within the team'

    put "#{settings}/ticket_type/#{type.id}", params: { type_name: "#{name} edited", color: '#654321' }, as: :json
    assert_response :success
    assert_equal [ "#{name} edited", '#654321' ], type.reload.slice(:name, :color).values

    put "#{settings}/ticket_type/#{type.id}", params: { color: 'red' }, as: :json
    assert_response :unprocessable_entity
    assert_equal '#654321', type.reload.color

    delete "#{settings}/ticket_type/#{type.id}"
    assert_redirected_to "#{settings}/ticket_type"
    refute TicketType.exists?(type.id)
  end

  def test_custom_type_in_use_cannot_be_edited_or_deleted
    sign_in administrator
    name = "itest used type #{SecureRandom.hex(3)}"
    post "#{settings}/ticket_type", params: { type_name: name }, as: :json
    assert_response :success
    type = team.ticket_types.find_by!(name:)
    IntegrationTests::Fixtures.ticket(team:, user: administrator, type_name: type.type_name)

    put "#{settings}/ticket_type/#{type.id}", params: { color: '#000000' }, as: :json
    assert_response :unprocessable_entity
    assert_equal I18n.t('teams.settings.ticket_type.cannot_edit_in_use'), response.parsed_body['error']

    delete "#{settings}/ticket_type/#{type.id}"
    assert_redirected_to "#{settings}/ticket_type"
    assert_equal I18n.t('teams.settings.ticket_type.cannot_delete_in_use'), flash[:alert]
    assert TicketType.exists?(type.id)
  end

  def test_system_types_are_never_deleted_or_renamed
    issue = team.ticket_types.find_by!(type_name: 'issue', is_system: true)
    sign_in administrator

    delete "#{settings}/ticket_type/#{issue.id}"
    assert_redirected_to "#{settings}/ticket_type"
    assert_equal I18n.t('teams.settings.ticket_type.not_found'), flash[:alert]
    assert TicketType.exists?(issue.id)

    put "#{settings}/ticket_type/#{issue.id}", params: { type_name: 'itest renamed issue' }, as: :json
    assert_response :unprocessable_entity
    assert_equal I18n.t('teams.settings.ticket_type.system_name_locked'), response.parsed_body['error']

    put "#{settings}/ticket_type/#{issue.id}", params: { visible: '0' }, as: :json
    assert_response :success
    refute issue.reload.visible?
    put "#{settings}/ticket_type/#{issue.id}", params: { visible: '1' }, as: :json
    assert issue.reload.visible?
  end

  # --- state sets --------------------------------------------------------------

  def test_custom_state_set_lifecycle
    sign_in administrator
    get "#{settings}/ticket_state"
    assert_response :success

    preset_name = "itest states #{SecureRandom.hex(3)}"
    post "#{settings}/ticket_state", params: { preset_name:, states: state_rows('itest') }
    assert_redirected_to "#{settings}/ticket_state"
    set = team.ticket_state_sets.custom.find_by!(name: preset_name)
    assert_equal TicketAttributes::STATE_PHASES.size, set.ticket_states.count

    post "#{settings}/ticket_state",
         params: { preset_name: "#{preset_name} partial", states: state_rows('itest').first(1).to_h }
    assert_redirected_to "#{settings}/ticket_state"
    missing = TicketAttributes::STATE_PHASES.drop(1).map { |phase| I18n.t("ticket_phases.#{phase}") }
    assert_equal I18n.t('teams.settings.ticket_state.phase_missing', phases: missing.join(', ')), flash[:alert]
    refute team.ticket_state_sets.exists?(name: "#{preset_name} partial"), 'every phase must be present'

    original_ids = set.ticket_state_ids
    edited = state_rows('renamed')
    original_ids.each_with_index { |id, index| edited.fetch(index.to_s)[:id] = id }
    put "#{settings}/ticket_state/#{set.id}", params: { preset_name: "#{preset_name} edited", states: edited }
    assert_redirected_to "#{settings}/ticket_state"
    assert_equal "#{preset_name} edited", set.reload.name
    assert set.ticket_states.all? { |state| state.title.start_with?('renamed ') }
    assert_equal original_ids, set.ticket_state_ids

    delete "#{settings}/ticket_state/#{set.id}"
    assert_redirected_to "#{settings}/ticket_state"
    refute TicketStateSet.exists?(set.id)
  end

  def test_reserved_phase_name_reports_the_affected_state_row
    sign_in administrator
    rows = state_rows('itest')
    rows.fetch('0')[:title] = '  pRoGrEsSiNg  '
    post "#{settings}/ticket_state", params: { preset_name: "itest reserved #{SecureRandom.hex(3)}", states: rows }, as: :json
    assert_response :unprocessable_entity
    assert_equal '0', response.parsed_body.fetch('row')
  end

  def test_state_set_used_by_a_type_cannot_be_deleted
    sign_in administrator
    preset_name = "itest used states #{SecureRandom.hex(3)}"
    post "#{settings}/ticket_state", params: { preset_name:, states: state_rows('itest') }
    set = team.ticket_state_sets.custom.find_by!(name: preset_name)
    post "#{settings}/ticket_type",
         params: { type_name: "itest #{preset_name}", ident_key: "T#{SecureRandom.hex(2).upcase}", ticket_state_set_id: set.id }, as: :json
    assert_response :success

    delete "#{settings}/ticket_state/#{set.id}"
    assert_redirected_to "#{settings}/ticket_state"
    assert_equal I18n.t('teams.settings.ticket_state.cannot_delete_in_use'), flash[:alert]
    assert TicketStateSet.exists?(set.id)
  end

  def test_toggle_a_system_state_preset_and_system_sets_cannot_be_deleted
    template = TicketStateSet.system.detect do |set|
      copy = team.ticket_state_sets.system_copies.find_by(name_i18n_key: set.name_i18n_key)
      copy && copy.id != team.ticket_state_set_id
    end or flunk('the team has a non-default system state preset')
    copy = team.ticket_state_sets.system_copies.find_by!(name_i18n_key: template.name_i18n_key)
    sign_in administrator

    put "#{settings}/ticket_state/#{template.id}/toggle", params: { enabled: '0' }, as: :json
    assert_response :success
    refute copy.reload.enabled?
    put "#{settings}/ticket_state/#{template.id}/toggle", params: { enabled: '1' }, as: :json
    assert copy.reload.enabled?

    delete "#{settings}/ticket_state/#{copy.id}"
    assert_equal I18n.t('teams.settings.ticket_state.not_found'), flash[:alert]
    assert TicketStateSet.exists?(copy.id)
  end

  # --- priority sets -----------------------------------------------------------

  # The dialog controller repoints the create form to a set's own action, where
  # a CSRF token bound to the create action would be refused
  def test_priority_dialog_token_is_accepted_on_the_update_action
    sign_in administrator
    original_set_id = team.reload.ticket_priority_set_id
    post "#{settings}/ticket_priority", params: { preset_name: "itest csrf #{SecureRandom.hex(3)}",
                                                 priorities: priority_rows('itest low') }
    set = team.ticket_priority_sets.custom.order(:id).last
    ActionController::Base.allow_forgery_protection = true
    get "#{settings}/ticket_priority"
    token = css_select("form[data-team-ticket-priority-target='form'] input[name='authenticity_token']").first['value']

    put "#{settings}/ticket_priority/#{set.id}",
        params: { authenticity_token: token, preset_name: set.name, priorities: priority_rows('itest high') }

    assert_redirected_to "#{settings}/ticket_priority"
    assert_equal [ 'itest high' ], set.reload.ticket_priorities.pluck(:name)
  ensure
    ActionController::Base.allow_forgery_protection = false
    team.reload.update!(ticket_priority_set_id: original_set_id) if original_set_id
  end

  def test_custom_priority_set_lifecycle
    sign_in administrator
    get "#{settings}/ticket_priority"
    assert_response :success
    original_set_id = team.reload.ticket_priority_set_id

    preset_name = "itest priorities #{SecureRandom.hex(3)}"
    post "#{settings}/ticket_priority", params: { preset_name:, priorities: priority_rows('itest low', 'itest high') }
    assert_redirected_to "#{settings}/ticket_priority"
    set = team.ticket_priority_sets.custom.find_by!(name: preset_name)
    assert_equal set.id, team.reload.ticket_priority_set_id, 'a new custom set becomes the team set'

    put "#{settings}/ticket_priority/#{set.id}",
        params: { preset_name: "#{preset_name} edited", priorities: priority_rows('itest p0', 'itest p1', 'itest p2') }
    assert_redirected_to "#{settings}/ticket_priority"
    assert_equal [ 'itest p0', 'itest p1', 'itest p2' ], set.reload.ticket_priorities.order(:serial).pluck(:name)

    delete "#{settings}/ticket_priority/#{set.id}"
    assert_equal I18n.t('teams.settings.ticket_priority.cannot_delete_in_use'), flash[:alert]
    assert TicketPrioritySet.exists?(set.id)

    preset = TicketPrioritySet.system.first or flunk('a system priority preset is seeded')
    post "#{settings}/ticket_priority", params: { ticket_priority_set_id: original_set_id || preset.id }
    assert_redirected_to "#{settings}/ticket_priority"
    refute_equal set.id, team.reload.ticket_priority_set_id

    delete "#{settings}/ticket_priority/#{set.id}"
    assert_redirected_to "#{settings}/ticket_priority"
    refute TicketPrioritySet.exists?(set.id)

    delete "#{settings}/ticket_priority/#{preset.id}"
    assert_equal I18n.t('teams.settings.ticket_priority.not_found'), flash[:alert]
    assert TicketPrioritySet.exists?(preset.id)
  end

  # --- access ------------------------------------------------------------------

  def test_members_without_the_settings_scope_are_refused
    issue = team.ticket_types.find_by!(type_name: 'issue', is_system: true)
    [ bob, IntegrationTests::Fixtures.create_user('itest-ticket-settings') ].each do |user|
      sign_in user
      %w[ticket_type ticket_state ticket_priority].each do |page|
        get "#{settings}/#{page}"
        assert_response :forbidden, "#{user.username} opens #{page}"
      end
      post "#{settings}/ticket_type", params: { type_name: 'itest denied type' }, as: :json
      assert_response :forbidden
      put "#{settings}/ticket_type/#{issue.id}", params: { visible: '0' }, as: :json
      assert_response :forbidden
      post "#{settings}/ticket_priority", params: { preset_name: 'itest denied', priorities: priority_rows('x') }
      assert_response :forbidden
    end
    refute team.ticket_types.exists?(name: 'itest denied type')
    assert issue.reload.visible?
  end
end
