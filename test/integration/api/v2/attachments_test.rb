# frozen_string_literal: true

require_relative 'e2e_helper'
require 'stringio'

# Attachments nested under their resource:
#   /namespaces/{ns}/repos/{repo}/releases/{id}/attachments[/{attachment_id}]
#   /namespaces/{ns}/repos/{repo}/issues/{ident}/attachments[/{attachment_id}]
#   /teams/{team}/tickets/{ident}/attachments[/{attachment_id}]
#   /teams/{team}/kb/docs/{id}/attachments[/{attachment_id}]
# Needs a token with the attachment scope (tests skip otherwise).
# Write tests attach files to e2e records they create and delete again — a
# team ticket (API_E2E_TEAM), an issue in sandbox_repo (API_E2E_SANDBOX_REPO)
# and a knowledge base doc — plus the fixed sandbox release of refs_test.rb
# (created on first use). Every uploaded file is deleted again.
class AttachmentsE2ETest < ApiE2E::TestCase
  REPO_BASE = '/namespaces/{namespace_path}/repos/{repo_path}'
  TEAM_BASE = '/teams/{team_namespace}'
  TEMPLATES = {
    release: "#{REPO_BASE}/releases/{id}/attachments",
    issue: "#{REPO_BASE}/issues/{ident}/attachments",
    ticket: "#{TEAM_BASE}/tickets/{ident}/attachments",
    kb_doc: "#{TEAM_BASE}/kb/docs/{id}/attachments"
  }.freeze
  FIXTURE_RELEASE = 'e2e-release-fixture'

  # --- helpers -----------------------------------------------------------

  def sandbox = repo_url(sandbox_repo)
  def team_base = "/teams/#{team_path}"
  def e2e_name(ext = 'txt') = "e2e-#{Time.now.to_i}-#{rand(10_000)}.#{ext}"

  def release_files(id) = "#{sandbox}/releases/#{id}/attachments"
  def issue_files(ident) = "#{sandbox}/issues/#{ident}/attachments"
  def ticket_files(ident) = "#{team_base}/tickets/#{ident}/attachments"
  def kb_doc_files(id) = "#{team_base}/kb/docs/#{id}/attachments"

  def file_form(name: e2e_name, content: 'e2e attachment')
    [ [ 'file', StringIO.new(content), { filename: name, content_type: 'text/plain' } ] ]
  end

  # Skips when the token lacks the attachment scope
  def list(url)
    resp = get(url)
    skip_if_insufficient_scope(resp)
    resp
  end

  # Uploads a file, yields the response and always deletes the file again
  def with_attachment(url, **form_opts)
    resp = post(url, form: file_form(**form_opts))
    skip_if_insufficient_scope(resp)
    assert_status 201, resp
    yield resp.json, resp
  ensure
    delete("#{url}/#{resp.json['id']}") if resp&.status == 201
  end

  def with_record(path, body, delete_key: 'id')
    resp = post(path, body)
    assert_status 201, resp
    record = resp.json
    yield record
  ensure
    delete("#{path}/#{record[delete_key]}") if record
  end

  def with_ticket(&)
    type = get("#{team_base}/ticket_types").json.find { |t| t['type_name'] != 'issue' } ||
           flunk("#{team_path} needs a team ticket type")
    with_record("#{team_base}/tickets", { title: "e2e-#{rand(10_000)}", ticket_type_id: type['id'] }, delete_key: 'ident', &)
  end

  def with_issue(&) = with_record("#{sandbox}/issues", { title: "e2e-#{rand(10_000)}" }, delete_key: 'ident', &)
  def with_kb_doc(&) = with_record("#{team_base}/kb/docs", { name: "e2e-#{rand(10_000)}" }, &)

  # The fixed sandbox release, created on first use
  def fixture_release
    self.class.cache[:attachments_release] ||= begin
      found = get("#{sandbox}/releases", per_page: 100).json.find { |r| r['tag_version'] == FIXTURE_RELEASE }
      found || post("#{sandbox}/releases", { tag_version: FIXTURE_RELEASE, title: 'e2e release', description: 'e2e notes' })
                 .tap { |r| assert_status 201, r }.json
    end
  end

  # Full lifecycle on one resource: upload, list, show, rename, duplicate
  # names, delete
  def assert_lifecycle(url, template)
    item = "#{template}/{attachment_id}"
    with_attachment(url) do |file, created|
      assert_matches_spec created, :post, template
      assert_equal 'e2e attachment'.bytesize, file['size']
      assert_equal me['id'], file.dig('uploader', 'id')
      assert created.header('location').to_s.end_with?("/api/v2#{url}/#{file['id']}")

      listed = list(url)
      assert_status 200, listed
      assert_paginated listed
      assert_matches_spec listed, :get, template
      assert_includes listed.json.map { |f| f['id'] }, file['id']

      shown = get("#{url}/#{file['id']}")
      assert_status 200, shown
      assert_matches_spec shown, :get, item
      refute_empty shown.json['download_url']

      renamed_to = e2e_name('md')
      renamed = patch("#{url}/#{file['id']}", { name: renamed_to })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, item
      assert_equal renamed_to, renamed.json['name']

      dup = post(url, form: file_form(name: renamed_to))
      assert_error dup, 409, 'conflict'
      assert_matches_spec dup, :post, template

      with_attachment(url) do |other|
        taken = patch("#{url}/#{other['id']}", { name: renamed_to })
        assert_error taken, 409, 'conflict'
        assert_matches_spec taken, :patch, item
      end

      blank = patch("#{url}/#{file['id']}", { name: ' ' })
      assert_error blank, 422, 'validation_failed'

      deleted = delete("#{url}/#{file['id']}")
      assert_status 204, deleted
      assert_matches_spec deleted, :delete, item
      assert_error get("#{url}/#{file['id']}"), 404, 'not_found'
    end
  end

  # --- reads -------------------------------------------------------------

  def test_unknown_resource
    { release: release_files(999_999_999), issue: issue_files('NOPE-999999'),
      ticket: ticket_files('NOPE-999999'), kb_doc: kb_doc_files(999_999_999) }.each do |key, url|
      resp = list(url)
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, TEMPLATES[key]
    end
  end

  def test_unknown_attachment
    resp = list("#{release_files(fixture_release['id'])}/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, "#{TEMPLATES[:release]}/{attachment_id}"
  end

  def test_requires_token
    assert_error get(release_files(1), token: nil), 401, 'unauthorized'
    assert_error get("#{ticket_files('T-1')}/1", token: nil), 401, 'unauthorized'
  end

  def test_release_source_archives_are_not_listed
    resp = list(release_files(fixture_release['id']))
    assert_status 200, resp
    archives = resp.json.map { |f| f['name'] }.grep(/\.(zip|tar\.gz)\z/)
    assert_empty archives, 'generated source archives must not be listed'
  end

  # --- lifecycle per resource (API_E2E_ALLOW_WRITE=1) --------------------

  def test_release_attachments
    skip 'writes disabled (set API_E2E_ALLOW_WRITE=1)' unless ApiE2E::Config.allow_write?

    assert_lifecycle(release_files(fixture_release['id']), TEMPLATES[:release])
  end

  def test_issue_attachments
    with_issue { |issue| assert_lifecycle(issue_files(issue['ident']), TEMPLATES[:issue]) }
  end

  def test_ticket_attachments
    with_ticket { |ticket| assert_lifecycle(ticket_files(ticket['ident']), TEMPLATES[:ticket]) }
  end

  def test_kb_doc_attachments
    with_kb_doc { |doc| assert_lifecycle(kb_doc_files(doc['id']), TEMPLATES[:kb_doc]) }
  end

  # An attachment is only reachable under the resource it belongs to
  def test_attachment_of_another_resource
    with_issue do |issue|
      with_attachment(issue_files(issue['ident'])) do |file|
        assert_error get("#{release_files(fixture_release['id'])}/#{file['id']}"), 404, 'not_found'
      end
    end
  end

  def test_upload_requires_file
    with_ticket do |ticket|
      resp = post(ticket_files(ticket['ident']), form: [ [ 'note', 'no file' ] ])
      skip_if_insufficient_scope(resp)
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, TEMPLATES[:ticket]
    end
  end

  def test_upload_to_unknown_resource
    resp = post(release_files(999_999_999), form: file_form)
    skip_if_insufficient_scope(resp)
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, TEMPLATES[:release]
  end

  def test_write_unknown_attachment
    url = "#{release_files(fixture_release['id'])}/999999999"
    item = "#{TEMPLATES[:release]}/{attachment_id}"
    resp = patch(url, { name: 'x.txt' })
    skip_if_insufficient_scope(resp)
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, item
    resp = delete(url)
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, item
  end
end
