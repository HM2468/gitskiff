# frozen_string_literal: true

require 'test_helper'

class ApiInternalGitApiTest < IntegrationTests::TestCase
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(alice, path: 'itest-internal-raw', visibility: 'public')
  end

  def signed_post(path, body)
    raw = body.to_json
    timestamp = Time.current.to_i.to_s
    nonce = SecureRandom.hex(16)
    signature = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token, method: 'POST', path:, timestamp:, nonce:, body: raw
    )
    post path, params: raw, headers: {
      'Content-Type' => 'application/json',
      'X-Internal-Timestamp' => timestamp,
      'X-Internal-Nonce' => nonce,
      'X-Internal-Signature' => signature
    }
  end

  def test_raw_authorization_returns_repo_and_blob_location
    signed_post '/api/v1/internal/authorize/raw', {
      pwn: repo.path_with_namespace,
      action: 'download_repo_raw',
      ref_with_path: "#{repo.default_branch}/README.md"
    }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal GitApi::BaseService::STATUS_SUCCESS, body['result']
    assert_equal repo.id, body['rid']
    assert_equal 'README.md', body['file_path']
  end

  def test_check_blob_returns_not_found_for_an_unknown_repository
    signed_post '/api/v1/internal/check-blob-block', {
      pwn: 'missing-itest-repo/missing-itest-repo',
      blob_oid: 'a' * 40,
      blob_path: 'README.md',
      blob_size: 1,
      commit_id: 'b' * 40
    }

    assert_response :not_found
    assert_equal GitApi::BaseService::STATUS_NOT_FOUND, JSON.parse(response.body)['result']
  end
end
