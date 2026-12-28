# frozen_string_literal: true

require_relative '../../../test_helper'

# Attachments nested under their resource:
#   /namespaces/{ns}/repos/{repo}/releases/{id}/attachments[/{attachment_id}]
#   /namespaces/{ns}/repos/{repo}/issues/{ident}/attachments[/{attachment_id}]
#   /teams/{team}/tickets/{ident}/attachments[/{attachment_id}]
#   /teams/{team}/kb/docs/{id}/attachments[/{attachment_id}]
# Object storage is the throwaway MinIO of the Procfile.test stack. Records
# (ticket / issue / KB doc / release) are created through the API under test
# or the fixtures builders and deleted again; every uploaded file is deleted
# again. See docs/testing/integration_test_plan.md §5.
class AttachmentsIntegrationTest < IntegrationTests::TestCase
  REPO_BASE = '/namespaces/{namespace_path}/repos/{repo_path}'
  TEAM_BASE = '/teams/{team_namespace}'
  TEMPLATES = {
    release: "#{REPO_BASE}/releases/{id}/attachments",
    issue: "#{REPO_BASE}/issues/{ident}/attachments",
    ticket: "#{TEAM_BASE}/tickets/{ident}/attachments",
    kb_doc: "#{TEAM_BASE}/kb/docs/{id}/attachments"
  }.freeze

  # --- helpers -----------------------------------------------------------

  # Shared by the class (TestCase.shared_fixture): every case uploads files
  # with unique names and deletes them again, so the repo and its release
  # never carry another case's attachments.
  shared_fixture(:attachments_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-attachments') }

  def sandbox = repo_url(attachments_repo.path_with_namespace)
  def team_base = "/teams/#{team_path}"
  def itest_name(ext = 'txt') = "itest-#{SecureRandom.hex(4)}.#{ext}"

  def release_files(id) = "#{sandbox}/releases/#{id}/attachments"
  def issue_files(ident) = "#{sandbox}/issues/#{ident}/attachments"
  def ticket_files(ident) = "#{team_base}/tickets/#{ident}/attachments"
  def kb_doc_files(id) = "#{team_base}/kb/docs/#{id}/attachments"

  # The release the release-attachment cases attach to (tag + release row)
  shared_fixture(:fixture_release) do
    IntegrationTests::Fixtures.release(attachments_repo, tag_version: "itest-att-#{SecureRandom.hex(4)}",
                                                         title: 'itest release', description: 'itest notes')
  end

  # Uploads a file, yields the response and always deletes the file again
  def with_attachment(url, name: itest_name)
    resp = api_post(url, form: { file: upload_file('itest attachment', filename: name, content_type: 'text/plain') })
    assert_status 201, resp
    yield resp.json, resp
  ensure
    api_delete("#{url}/#{resp.json['id']}") if resp&.status == 201
  end

  def with_record(path, body, delete_key: 'id')
    resp = api_post(path, body)
    assert_status 201, resp
    record = resp.json
    yield record
  ensure
    api_delete("#{path}/#{record[delete_key]}") if record
  end

  def with_ticket(&)
    type = api_get("#{team_base}/ticket_types").tap { |r| assert_status 200, r }.json
              .find { |t| t['type_name'] != 'issue' } ||
            flunk("#{team_path} needs a team ticket type")
    with_record("#{team_base}/tickets", { title: "itest-#{SecureRandom.hex(4)}", ticket_type_id: type['id'] },
                delete_key: 'ident', &)
  end

  def with_issue(&) = with_record("#{sandbox}/issues", { title: "itest-#{SecureRandom.hex(4)}" }, delete_key: 'ident', &)
  def with_kb_doc(&) = with_record("#{team_base}/kb/docs", { name: "itest-#{SecureRandom.hex(4)}" }, &)

  # Full lifecycle on one resource: upload, list, show, rename, duplicate
  # names, delete
  def assert_lifecycle(url, template)
    item = "#{template}/{attachment_id}"
    with_attachment(url) do |file, created|
      assert_matches_spec created, :post, template
      assert_equal 'itest attachment'.bytesize, file['size']
      assert_equal me['id'], file.dig('uploader', 'id')
      assert created.header('location').to_s.end_with?("/api/v2#{url}/#{file['id']}")

      listed = api_get(url)
      assert_status 200, listed
      assert_paginated listed
      assert_matches_spec listed, :get, template
      assert_includes listed.json.map { |f| f['id'] }, file['id']

      shown = api_get("#{url}/#{file['id']}")
      assert_status 200, shown
      assert_matches_spec shown, :get, item
      refute_empty shown.json['download_url']

      renamed_to = itest_name('md')
      renamed = api_patch("#{url}/#{file['id']}", { name: renamed_to })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, item
      assert_equal renamed_to, renamed.json['name']

      dup = api_post(url, form: { file: upload_file('itest attachment', filename: renamed_to, content_type: 'text/plain') })
      assert_error dup, 409, 'conflict'
      assert_matches_spec dup, :post, template

      with_attachment(url, name: itest_name) do |other|
        taken = api_patch("#{url}/#{other['id']}", { name: renamed_to })
        assert_error taken, 409, 'conflict'
        assert_matches_spec taken, :patch, item
      end

      blank = api_patch("#{url}/#{file['id']}", { name: ' ' })
      assert_error blank, 422, 'validation_failed'

      deleted = api_delete("#{url}/#{file['id']}")
      assert_equal 204, deleted.status
      assert_matches_spec deleted, :delete, item
      assert_error api_get("#{url}/#{file['id']}"), 404, 'not_found'
    end
  end

  # --- reads ----------------------------------------------------------------

  def test_unknown_resource
    { release: release_files(999_999_999), issue: issue_files('NOPE-999999'),
      ticket: ticket_files('NOPE-999999'), kb_doc: kb_doc_files(999_999_999) }.each do |key, url|
      resp = api_get(url)
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, TEMPLATES[key]
    end
  end

  def test_unknown_attachment
    resp = api_get("#{release_files(fixture_release['id'])}/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, "#{TEMPLATES[:release]}/{attachment_id}"
  end

  def test_requires_token
    assert_error api_get(release_files(1), token: nil), 401, 'unauthorized'
    assert_error api_get("#{ticket_files('T-1')}/1", token: nil), 401, 'unauthorized'
  end

  def test_release_source_archives_are_not_listed
    resp = api_get(release_files(fixture_release['id']))
    assert_status 200, resp
    archives = resp.json.map { |f| f['name'] }.grep(/\.(zip|tar\.gz)\z/)
    assert_empty archives, 'generated source archives must not be listed'
  end

  # --- lifecycle per resource ---------------------------------------------

  def test_release_attachments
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
        assert_error api_get("#{release_files(fixture_release['id'])}/#{file['id']}"), 404, 'not_found'
      end
    end
  end

  def test_upload_requires_file
    with_ticket do |ticket|
      resp = api_post(ticket_files(ticket['ident']), form: { note: 'no file' })
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, TEMPLATES[:ticket]
    end
  end

  def test_upload_to_unknown_resource
    resp = api_post(release_files(999_999_999),
                    form: { file: upload_file('itest attachment', filename: itest_name, content_type: 'text/plain') })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, TEMPLATES[:release]
  end

  def test_write_unknown_attachment
    url = "#{release_files(fixture_release['id'])}/999999999"
    item = "#{TEMPLATES[:release]}/{attachment_id}"
    resp = api_patch(url, { name: 'x.txt' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, item
    resp = api_delete(url)
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, item
  end
end
