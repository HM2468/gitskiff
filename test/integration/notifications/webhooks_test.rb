# frozen_string_literal: true

require_relative '../../test_helper'
require 'socket'

# Configure a team webhook through its Web UI, then receive the explicit test
# event plus real ticket and pull request events over HTTP. The TCP listener is
# process-local; the blocker bypass is limited to this localhost receiver, and
# SSRF rejection is covered separately by UrlBlockerTest.
class WebhooksIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-webhooks', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end

  setup { sign_in administrator }

  def test_webhook_test_ticket_and_pull_request_events_deliver_signed_v1_payloads
    server = TCPServer.new('127.0.0.1', 0)
    receiver = Thread.new { 3.times.map { read_http_request(server) } }
    url = "http://127.0.0.1:#{server.addr[1]}/events"
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }

    post "/#{team.path}/settings/web_hooks", params: {
      web_hook: {
        title: 'integration receiver', url:, event_keys: [ 'ticket.created' ],
        auth_type: 'hmac', auth_header: 'X-Hub-Signature-256', auth_secret: 'itest-secret'
      }
    }
    assert_response :redirect
    hook = team.hooks.order(:id).last or flunk('the Web settings form created a hook')

    post "/#{team.path}/settings/web_hooks/#{hook.id}/test", params: { event_key: 'ticket.created' }
    assert_response :redirect
    test_delivery = hook.deliveries.joins(:notify_event)
                            .where("notify_events.metadata @> ?", { test: true }.to_json).first!
    assert test_delivery.delivered?

    ticket_type = team.ticket_types.find_by!(type_name: 'issue')
    created = api_post("/teams/#{team.path}/tickets",
                       { title: 'itest webhook ticket', ticket_type_id: ticket_type.id,
                         assignee_id: bob.id }, token: token_for(alice))
    assert_status 201, created
    real_event = NotifyEvent.where(team_id: team.id, event_key: 'ticket.created',
                                   subject_type: 'Ticket', subject_id: created.json['id'].to_s).sole
    real_delivery = hook.deliveries.find_by!(notify_event: real_event)
    assert real_delivery.delivered?

    repo = IntegrationTests::Fixtures.create_repo(team, path: 'webhook-pr', user: administrator)
    post "/#{repo.path_with_namespace}/settings/web_hooks", params: {
      web_hook: {
        title: 'integration pull request receiver', url:, event_keys: [ 'pull_request.created' ],
        auth_type: 'hmac', auth_header: 'X-Hub-Signature-256', auth_secret: 'itest-secret'
      }
    }
    assert_response :redirect
    pull_request_hook = repo.hooks.order(:id).last or flunk('the repository settings form created a hook')

    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest webhook pull request', user: alice)
    pull_event = NotifyEvent.find_by!(team_id: team.id, event_key: 'pull_request.created',
                                      subject_type: 'PullRequest', subject_id: pull.id.to_s)
    pull_delivery = pull_request_hook.deliveries.find_by!(notify_event: pull_event)
    assert pull_delivery.delivered?

    requests = receiver.value
    test_request, event_request, pull_request_event = requests
    assert_payload_request test_request, expected_test: true
    assert_payload_request event_request, expected_test: false
    assert_equal 'ticket.created', event_request[:payload]['event']
    assert_equal 'ticket', event_request[:payload]['object_type']
    assert_equal created.json['id'].to_i, event_request[:payload].dig('object', 'id')
    assert_payload_request pull_request_event, expected_test: false
    assert_equal 'pull_request.created', pull_request_event[:payload]['event']
    assert_equal 'pull_request', pull_request_event[:payload]['object_type']
    assert_equal pull.id, pull_request_event[:payload].dig('object', 'id')
  ensure
    restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    receiver&.kill if receiver&.alive?
    receiver&.join
    server&.close
  end

  # Non-default auth config (a Stripe-style sign/value template instead of the GitHub
  # defaults) plus custom headers: proves the hook's own templates — not just the
  # X-Hub-Signature-256 default already exercised above — drive what the receiver gets.
  def test_webhook_custom_headers_and_templated_hmac_signature
    server = TCPServer.new('127.0.0.1', 0)
    receiver = Thread.new { read_http_request(server) }
    url = "http://127.0.0.1:#{server.addr[1]}/custom"
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }

    post "/#{team.path}/settings/web_hooks", params: {
      web_hook: {
        title: 'integration custom headers receiver', url:, event_keys: [ 'ticket.created' ],
        auth_type: 'hmac', auth_header: 'Stripe-Signature', auth_secret: 'itest-secret-2',
        auth_config: { algorithm: 'sha256', encoding: 'hex',
                       sign_template: '{timestamp}.{body}', value_template: 't={timestamp},v1={signature}' },
        custom_headers: [ { name: 'X-Itest-Custom', value: 'custom-{event}-{delivery_id}' } ]
      }
    }
    assert_response :redirect
    hook = team.hooks.order(:id).last or flunk('the Web settings form created a hook')
    assert_equal(
      { 'algorithm' => 'sha256', 'encoding' => 'hex',
        'sign_template' => '{timestamp}.{body}', 'value_template' => 't={timestamp},v1={signature}' },
      hook.hmac_config, 'the configured sign/value templates are stored, not the GitHub defaults'
    )

    post "/#{team.path}/settings/web_hooks/#{hook.id}/test", params: { event_key: 'ticket.created' }
    assert_response :redirect

    request = receiver.value
    assert_equal '1', request[:headers]['X-Gitskiff-Webhook-Version']
    timestamp   = request[:headers]['X-Gitskiff-Timestamp']
    delivery_id = request[:headers]['X-Gitskiff-Delivery']
    event       = request[:headers]['X-Gitskiff-Event']

    assert_equal "custom-#{event}-#{delivery_id}", request[:headers]['X-Itest-Custom'],
                 'custom header template placeholders resolve to the attempt context'

    signature = OpenSSL::HMAC.hexdigest('SHA256', 'itest-secret-2', "#{timestamp}.#{request[:body]}")
    assert_equal "t=#{timestamp},v1=#{signature}", request[:headers]['Stripe-Signature'],
                 'the templated signature header, not the default X-Hub-Signature-256 shape, carries the HMAC'
    refute request[:headers].key?('X-Hub-Signature-256')
  ensure
    restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    receiver&.kill if receiver&.alive?
    receiver&.join
    server&.close
  end

  private

  def read_http_request(server)
    client = server.accept
    request_line = client.gets.to_s
    headers = {}
    while (line = client.gets) && line != "\r\n"
      name, value = line.split(':', 2)
      headers[name] = value.to_s.strip
    end
    body = client.read(headers.fetch('Content-Length').to_i)
    client.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
    { request_line:, headers:, body:, payload: JSON.parse(body) }
  ensure
    client&.close
  end

  def assert_payload_request(request, expected_test:)
    assert_match(/\APOST \/events HTTP\//, request[:request_line])
    assert_equal '1', request[:headers]['X-Gitskiff-Webhook-Version']
    assert_equal request[:payload]['event'], request[:headers]['X-Gitskiff-Event']
    assert_equal request[:payload]['delivery_id'].to_s, request[:headers]['X-Gitskiff-Delivery']
    assert_equal expected_test, request[:payload]['test']

    signature = OpenSSL::HMAC.hexdigest('SHA256', 'itest-secret', request[:body])
    assert_equal "sha256=#{signature}", request[:headers]['X-Hub-Signature-256']
  end
end
