# frozen_string_literal: true

require_relative '../../test_helper'
require 'socket'

# Web-only team administration under /:team/settings and /:team/members:
# custom roles, templates, labels, basic info / path / avatar, member block /
# activate / remark and webhook redelivery. Every case works on a team of
# its own, created through the production service, so path changes and
# role deletions never touch the demo team other lanes read.
class TeamAdministrationIntegrationTest < IntegrationTests::TestCase
  setup { sign_in administrator }

  def new_team(members: {})
    IntegrationTests::Fixtures.create_team('itest-team-admin', members:)
  end

  # --- roles ---------------------------------------------------------------

  # The role pages point at the product rules in the user manual, in a new
  # tab: the list and the role form's repository role hint at team roles
  def test_role_pages_link_to_the_manual
    team = new_team
    manual = "/manual"
    get "/#{team.path}/settings/roles"
    assert_response :success
    assert_select "a[href='#{manual}/team_roles'][target='_blank'][rel='noopener']", 1
    get "/#{team.path}/settings/roles/new"
    assert_response :success
    assert_select "a[href='#{manual}/team_roles'][target='_blank'][rel='noopener']", 1
  end

  def test_custom_role_create_update_and_delete
    team = new_team
    post "/#{team.path}/settings/roles", params: {
      team_role: { name: 'itest labeler', description: 'labels only' },
      permissions: { admin: { team_setting: %w[label] } }
    }
    assert_response :redirect
    role = team.team_roles.find_by!(name: 'itest labeler')
    refute role.system_default

    put "/#{team.path}/settings/roles/#{role.id}", params: {
      team_role: { name: 'itest curator', description: 'labels and templates' },
      permissions: { admin: { team_setting: %w[label template] } }
    }
    assert_response :redirect
    role.reload
    assert_equal 'itest curator', role.name

    member = team.team_members.create!(user_id: carol.id, role_id: role.id, active: true)
    assert carol.can?(:label_team_setting, team)
    assert carol.can?(:template_team_setting, team)
    refute carol.can?(:role_team_setting, team)

    # A role still assigned to a member is kept
    delete "/#{team.path}/settings/roles/#{role.id}"
    assert_response :redirect
    assert TeamRole.exists?(role.id)

    member.destroy!
    delete "/#{team.path}/settings/roles/#{role.id}"
    assert_response :redirect
    refute TeamRole.exists?(role.id)
  end

  def test_builtin_roles_are_read_only
    team = new_team
    developer = team.available_roles.find_by!(ident: TeamRole::DEVELOPER)

    put "/#{team.path}/settings/roles/#{developer.id}", params: { team_role: { name: 'itest renamed' } }
    assert_response :redirect
    refute_equal 'itest renamed', developer.reload.name

    delete "/#{team.path}/settings/roles/#{developer.id}"
    assert_response :redirect
    assert TeamRole.exists?(developer.id)
  end

  def test_settings_scopes_follow_the_role_bits
    team = new_team
    role = team.team_roles.create!(name: 'itest label only', ident: TeamRole::DEFAULT_IDENT, system_default: false)
    role.permissions_1, role.permissions_2 = TeamRole.permissions_from_actions('admin' => { 'team_setting' => %w[label] })
    role.save!
    team.team_members.create!(user_id: carol.id, role_id: role.id, active: true)
    sign_in carol

    get "/#{team.path}/settings/labels"
    assert_response :success

    get "/#{team.path}/settings/roles"
    assert_response :forbidden
    get "/#{team.path}/settings/templates"
    assert_response :forbidden
    put "/#{team.path}/settings/update", params: { name: 'itest hijacked' }
    assert_response :forbidden
    refute_equal 'itest hijacked', team.reload.name

    # The settings tab sends a user without the general bit to a scope they hold
    get "/#{team.path}/settings"
    assert_redirected_to %r{/settings/labels\z}
  end

  # --- templates -------------------------------------------------------------

  def test_templates_store_only_customized_content
    team = new_team
    resolver = TeamTemplates::Resolver.new(team)
    system_content = resolver.system_content(TeamTemplate::KIND_PULL_REQUEST)

    get "/#{team.path}/settings/templates"
    assert_response :success

    put "/#{team.path}/settings/templates/pull_request", params: { content: "## itest custom\n" }
    assert_response :redirect
    record = team.team_templates.find_by!(kind: TeamTemplate::KIND_PULL_REQUEST)
    assert_equal "## itest custom\n", record.content
    assert_equal "## itest custom\n", TeamTemplates::Resolver.new(team).content(TeamTemplate::KIND_PULL_REQUEST)

    # Saving the system template again (modulo line endings) drops the row
    put "/#{team.path}/settings/templates/pull_request", params: { content: "#{system_content.gsub("\n", "\r\n")}\n" }
    assert_response :redirect
    refute team.team_templates.exists?(kind: TeamTemplate::KIND_PULL_REQUEST)

    type = IntegrationTests::Fixtures.ticket_type(team, 'issue')
    put "/#{team.path}/settings/templates/ticket/#{type.id}", params: { content: 'itest issue body' }
    assert_response :redirect
    assert_equal 'itest issue body',
                 team.team_templates.find_by!(kind: TeamTemplate::KIND_TICKET, ticket_type_id: type.id).content

    delete "/#{team.path}/settings/templates/ticket/#{type.id}"
    assert_response :redirect
    refute team.team_templates.exists?(kind: TeamTemplate::KIND_TICKET, ticket_type_id: type.id)
    assert_equal resolver.system_content(TeamTemplate::KIND_TICKET, type),
                 TeamTemplates::Resolver.new(team).content(TeamTemplate::KIND_TICKET, ticket_type: type)

    # Ticket types of another team are not addressable
    foreign_type = IntegrationTests::Fixtures.ticket_type(new_team, 'issue')
    get "/#{team.path}/settings/templates/ticket/#{foreign_type.id}"
    assert_response :not_found
  end

  # --- labels ----------------------------------------------------------------

  def test_label_create_update_and_delete
    team = new_team
    get "/#{team.path}/settings/labels"
    assert_response :success

    post "/#{team.path}/settings/labels", params: { label: { name: 'itest-label', color: '#ff0000', description: 'x' } }
    assert_response :redirect
    label = team.labels.find_by!(name: 'itest-label')
    assert_equal 'ff0000', label.color

    # Duplicate names are rejected with an alert, not a second row
    post "/#{team.path}/settings/labels", params: { label: { name: 'itest-label', color: '#00ff00' } }
    assert_response :redirect
    assert_predicate flash[:alert], :present?
    assert_equal 1, team.labels.where(name: 'itest-label').count

    put "/#{team.path}/settings/labels/#{label.id}", params: { label: { name: 'itest-label-renamed', color: '#0000ff' } }
    assert_response :redirect
    assert_equal %w[itest-label-renamed 0000ff], label.reload.values_at(:name, :color)

    delete "/#{team.path}/settings/labels/#{label.id}"
    assert_response :redirect
    refute team.labels.exists?(label.id)
  end

  # --- general settings ------------------------------------------------------

  def test_general_settings_update_name_path_and_avatar
    team = new_team
    get "/#{team.path}/settings"
    assert_response :success

    put "/#{team.path}/settings/update", params: { name: 'itest renamed team', description: 'itest description' }
    assert_response :redirect
    assert_equal [ 'itest renamed team', 'itest description' ], team.reload.values_at(:name, :description)

    # An over-long name is rejected
    put "/#{team.path}/settings/update", params: { name: 'x' * 36 }
    assert_predicate flash[:alert], :present?
    assert_equal 'itest renamed team', team.reload.name

    new_path = "#{team.path}-moved"
    put "/#{team.path}/settings/update_path", params: { path: new_path }
    assert_redirected_to "/#{new_path}/settings"
    team.reload
    assert_equal [ new_path, new_path ], [ team.path, team.complete_path ]
    assert_equal new_path, team.namespace.reload.path

    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
    post "/#{new_path}/settings/upload_avatar", params: { file: upload_file(png, filename: 'avatar.png', content_type: 'image/png') }
    assert_redirected_to "/#{new_path}/settings"
    assert_nil flash[:alert]
    assert_match %r{\A/images/.+/avatars/team/#{team.id}_\d+\.png\z}, team.reload.avatar_url

    # Non-image uploads are refused and keep the current avatar
    avatar = team.avatar_url
    post "/#{new_path}/settings/upload_avatar", params: { file: upload_file('text', filename: 'a.txt', content_type: 'text/plain') }
    assert_predicate flash[:alert], :present?
    assert_equal avatar, team.reload.avatar_url
  end

  # A renamed team keeps its old address: the rename records one namespace
  # path history and none for the repositories — the namespace is resolved
  # first and the repositories follow from its id — so every old repository
  # path keeps resolving for git, as it does after a username change
  def test_renamed_team_keeps_its_old_repository_paths
    team = new_team
    old_path = team.path
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-old-address', user: administrator)

    put "/#{old_path}/settings/update_path", params: { path: "#{old_path}-moved" }
    assert_redirected_to "/#{old_path}-moved/settings"

    assert_equal [ old_path ], NsPathHistory.where(namespace_id: team.namespace.id).pluck(:used_path)
    assert_empty RepoPathHistory.where(repo_id: repo.id), 'a namespace rename writes no repository path history'
    assert_equal repo.id, Repo.find_with_namespace("#{old_path}/#{repo.path}")&.id, 'the old address resolves through the path histories'
    assert_equal repo.id, Repo.find_with_namespace("#{old_path}-moved/#{repo.path}")&.id
  end

  # A path the namespace rules refuse — a reserved word, a malformed one, one a
  # user's namespace already has — is refused by the form with its reason; the
  # team and its namespace row keep their path
  def test_team_path_change_refuses_a_reserved_or_malformed_path
    team = new_team

    [ 'admin', 'bad path', bob.username ].each do |path|
      put "/#{team.path}/settings/update_path", params: { path: }
      assert_redirected_to "/#{team.path}/settings"
      assert_predicate flash[:alert], :present?, "#{path} is refused"
      assert_equal team.path, team.reload.path
      assert_equal team.path, team.namespace.reload.path
    end
  end

  # --- members ---------------------------------------------------------------

  def test_member_block_activate_and_remark
    team = new_team(members: { bob => TeamRole::DEVELOPER })
    member = team.member(bob)

    patch "/#{team.path}/members/#{member.id}/remark", params: { remark: 'itest backend' }
    assert_response :redirect
    assert_equal 'itest backend', member.reload.remark

    patch "/#{team.path}/members/#{member.id}/remark", params: { remark: '  ' }
    assert_nil member.reload.remark

    post "/#{team.path}/members/#{member.id}/block"
    assert_response :redirect
    refute member.reload.active?

    post "/#{team.path}/members/#{member.id}/activate"
    assert_response :redirect
    assert member.reload.active?

    # The owner is never blocked
    owner = team.member(administrator)
    post "/#{team.path}/members/#{owner.id}/block"
    assert_response :redirect
    assert owner.reload.active?
  end

  def test_developer_cannot_manage_members
    team = new_team(members: { bob => TeamRole::DEVELOPER, carol => TeamRole::DEVELOPER })
    member = team.member(carol)
    sign_in bob

    post "/#{team.path}/members/#{member.id}/block"
    assert_response :forbidden
    patch "/#{team.path}/members/#{member.id}/remark", params: { remark: 'itest' }
    assert_response :forbidden
    assert member.reload.active?
    refute_equal 'itest', member.remark
  end

  # --- webhooks --------------------------------------------------------------

  def test_webhook_delivery_can_be_redelivered
    server = TCPServer.new('127.0.0.1', 0)
    receiver = Thread.new { 2.times.map { read_http_request(server) } }
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }
    team = new_team

    post "/#{team.path}/settings/web_hooks", params: {
      web_hook: { title: 'itest redeliver', url: "http://127.0.0.1:#{server.addr[1]}/events",
                  event_keys: [ 'ticket.created' ], auth_type: 'none' }
    }
    assert_response :redirect
    hook = team.hooks.where(repo_id: nil).order(:id).last or flunk('the settings form created a hook')

    post "/#{team.path}/settings/web_hooks/#{hook.id}/test", params: { event_key: 'ticket.created' }
    assert_response :redirect
    original = hook.deliveries.sole

    post "/#{team.path}/settings/web_hooks/#{hook.id}/deliveries/#{original.id}/redeliver"
    assert_redirected_to "/#{team.path}/settings/web_hooks/#{hook.id}/deliveries"
    copy = hook.deliveries.where.not(id: original.id).sole
    assert_equal original.notify_event_id, copy.notify_event_id
    assert copy.reload.delivered?

    first, second = receiver.value
    assert_equal first[:payload]['event'], second[:payload]['event']
    refute_equal first[:headers]['X-Gitskiff-Delivery'], second[:headers]['X-Gitskiff-Delivery']

    get "/#{team.path}/settings/web_hooks/#{hook.id}/deliveries"
    assert_response :success
  ensure
    restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    receiver&.kill if receiver&.alive?
    receiver&.join
    server&.close
  end

  private

  def read_http_request(server)
    client = server.accept
    client.gets
    headers = {}
    while (line = client.gets) && line != "\r\n"
      name, value = line.split(':', 2)
      headers[name] = value.to_s.strip
    end
    body = client.read(headers.fetch('Content-Length').to_i)
    client.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
    { headers:, payload: JSON.parse(body) }
  ensure
    client&.close
  end
end
