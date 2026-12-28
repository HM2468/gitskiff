# frozen_string_literal: true

require 'test_helper'

# The v1 body is a public contract (docs/api/webhooks.md): fixed keys, whitelisted
# fields, and no account emails.
class Webhooks::V1::PayloadTest < ActiveSupport::TestCase
  USER = { 'id' => 7, 'name' => 'Ann', 'username' => 'ann', 'email' => 'ann@example.com',
           'avatar_url' => nil, 'url' => 'http://x/ann', 'remark' => 'lead' }.freeze
  REPO = { 'id' => 3, 'name' => 'App', 'path' => 'app', 'path_with_namespace' => 'acme/app',
           'name_with_namespace' => 'Acme / App', 'private' => true, 'url' => 'http://x/acme/app',
           'default_branch' => 'main', 'description' => nil }.freeze

  def payload(subject, metadata: {})
    {
      'event' => 'ticket.state_changed', 'event_id' => 11, 'occurred_at' => '2026-09-30T00:00:00Z',
      'actor' => USER, 'team' => { 'id' => 2, 'name' => 'Acme', 'path' => 'acme', 'url' => 'http://x/acme' },
      'metadata' => metadata, 'subject' => subject, 'presentation' => { 'title' => 'internal' }
    }
  end

  test 'envelope keys are fixed' do
    body = Webhooks::V1::Payload.build(payload(nil), delivery_id: 5)

    assert_equal %w[event action event_id delivery_id occurred_at test sender team repository
                    object_type object changes details], body.keys
    assert_equal 'state_changed', body['action']
    assert_equal 5, body['delivery_id']
    assert_nil body['object']
    assert_equal({}, body['changes'])
  end

  test 'users never carry email or remark' do
    subject = { 'type' => 'Ticket', 'id' => 1, 'author' => USER, 'assignee' => USER, 'collaborators' => [ USER ], 'repo' => REPO }
    json = Webhooks::V1::Payload.build(payload(subject), delivery_id: 5).to_json

    assert_not_includes json, 'ann@example.com'
    assert_not_includes json, 'remark'
    assert_not_includes json, 'internal'
  end

  test 'ticket object, repository and changes are projected' do
    changes = { 'state' => { 'from' => { 'id' => 1, 'name' => 'Open' }, 'to' => { 'id' => 2, 'name' => 'Done' } } }
    subject = { 'type' => 'Ticket', 'id' => 1, 'ident' => '#A1', 'title' => 'T', 'author' => USER, 'repo' => REPO, 'secret' => 'x' }
    body = Webhooks::V1::Payload.build(payload(subject, metadata: { 'changes' => changes, 'collaborator_id' => 9, 'test' => true }), delivery_id: 5)

    assert_equal 'ticket', body['object_type']
    assert_equal '#A1', body.dig('object', 'ident')
    assert_not body['object'].key?('secret')
    assert_not body['object'].key?('repo')
    assert_equal 'acme/app', body.dig('repository', 'full_path')
    assert_equal changes, body['changes']
    assert_equal({ 'user_id' => 9 }, body['details'])
    assert body['test']
  end

  test 'symbol-keyed payloads (fresh serializer output) are accepted' do
    subject = { type: 'Push', ref: 'refs/heads/main', commits: [ { id: 'abc', author: { name: 'A', email: 'a@git' } } ], repo: REPO }
    body = Webhooks::V1::Payload.build(payload(subject), delivery_id: 5)

    assert_equal 'push', body['object_type']
    assert_equal 'a@git', body.dig('object', 'commits', 0, 'author', 'email')
    assert_nil body.dig('object', 'head_commit')
  end
end
