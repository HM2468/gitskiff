# frozen_string_literal: true

require_relative '../../test_helper'
require 'net/http'
require 'zip'
require 'rubygems/package'

# Web branch / tag / release pages: the branch list with its ahead / behind
# counts, branch create and delete through the Web forms, the tag list and
# tag forms, tag archive downloads (real archives served from MinIO) and the
# release list. Tag / release deletion and the release forms live in
# web_writes_test.rb. In the team alice is a developer (push rights), bob a
# member (read only); administrator owns the team.
class RepoRefsPagesIntegrationTest < IntegrationTests::TestCase
  TAGGED_CONTENT = "itest tagged content\n"

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-refs-pages', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'repo-refs-pages', user: administrator,
                                                 files: { 'docs/tagged.txt' => TAGGED_CONTENT })
  end

  def base = "/#{repo.path_with_namespace}"

  # A fresh repository handle: the fixture's one caches its ref lists
  def repository = Repo.find(repo.id).repository

  def unique(prefix) = "#{prefix}-#{SecureRandom.hex(3)}"

  def add_file(target, branch:, path:)
    IntegrationTests::Fixtures.commit(target, branch:, user: administrator, message: "itest: #{path}",
                                              files: [ { method: 'add', path:, content: "#{path}\n" } ])
  end

  # Branch-table rows by branch name: [behind, ahead] cell texts
  def diverge_cells(body)
    Nokogiri::HTML(body).css('tbody tr').to_h do |tr|
      cells = tr.css('td')
      [ cells[0].at_css('a')&.text&.strip, [ cells[2].text.strip, cells[3].text.strip ] ]
    end
  end

  # --- branches ------------------------------------------------------------------

  def test_branch_list_shows_ahead_and_behind_counts_and_filters
    target = IntegrationTests::Fixtures.create_repo(team, path: 'repo-refs-diverge', user: administrator)
    ahead = unique('itest-ahead')
    behind = unique('itest-behind')
    IntegrationTests::Fixtures.branch(target, name: behind)
    add_file(target, branch: ahead, path: 'ahead-1.txt')
    add_file(target, branch: ahead, path: 'ahead-2.txt')
    add_file(target, branch: target.default_branch, path: 'main-only.txt')

    sign_in bob
    get "/#{target.path_with_namespace}/branches", params: { tab: 'all' }
    assert_response :success
    cells = diverge_cells(response.body)
    assert_equal %w[1 2], cells[ahead], 'one default-branch commit missing, two of its own'
    assert_equal %w[1 0], cells[behind]

    get "/#{target.path_with_namespace}/branches", params: { tab: 'all', q: 'itest-ahead' }
    assert_response :success
    assert_equal [ ahead ], diverge_cells(response.body).keys

    # Fresh branches are all active; nothing is stale yet
    get "/#{target.path_with_namespace}/branches", params: { tab: 'stale' }
    assert_response :success
    assert_empty diverge_cells(response.body)
    assert_includes response.body, I18n.t('repos.branches.no_branches')

    get "/#{target.path_with_namespace}/branches", params: { tab: 'active' }
    assert_response :success
    assert_equal [ ahead, behind ].sort, diverge_cells(response.body).keys.sort

    get "/#{target.path_with_namespace}/branches"
    assert_response :success
    overview = diverge_cells(response.body)
    assert_equal %w[— —], overview[target.default_branch], 'the default branch has no counts'
    assert_equal %w[1 2], overview[ahead]
  end

  def test_create_a_branch_from_the_web_form
    name = unique('itest-web-branch')
    source = unique('itest-source')
    source_commit = add_file(repo, branch: source, path: 'source.txt')

    sign_in bob
    post "#{base}/branches", params: { branch_name: name, source_ref: repo.default_branch }
    assert_nil repository.find_branch(name), 'a reader cannot create branches'

    sign_in alice
    post "#{base}/branches", params: { branch_name: name, source_ref: source }
    assert_redirected_to "#{base}/branches"
    assert_equal I18n.t('repos.branches.create_success', name:), flash[:notice]
    assert_equal source_commit.id, repository.find_branch(name).target

    post "#{base}/branches", params: { branch_name: name }
    assert_redirected_to "#{base}/branches"
    assert flash[:alert].present?, 'a duplicate branch name is refused'
  end

  def test_delete_a_branch_from_the_web
    name = unique('itest-web-delete')
    IntegrationTests::Fixtures.branch(repo, name:)

    sign_in bob
    delete "#{base}/branches/#{name}"
    assert repository.find_branch(name), 'a reader cannot delete branches'

    sign_in alice
    delete "#{base}/branches/#{name}"
    assert_redirected_to "#{base}/branches"
    assert_equal I18n.t('repos.branches.delete_success', name:), flash[:notice]
    assert_nil repository.find_branch(name)

    delete "#{base}/branches/#{name}"
    assert_equal I18n.t('repos.branches.errors.not_found'), flash[:alert]

    delete "#{base}/branches/#{repo.default_branch}"
    assert_equal I18n.t('repos.branches.errors.cannot_delete_default'), flash[:alert]
    assert repository.find_branch(repo.default_branch)
  end

  def test_list_and_delete_a_branch_with_slashes_and_dots
    name = "dependency-management/nested/#{unique('github-go-jose-v4')}.x"
    IntegrationTests::Fixtures.branch(repo, name:)

    sign_in alice
    get "#{base}/branches", params: { tab: 'all', q: name }
    assert_response :success
    assert_includes response.body, name

    path = Rails.application.routes.url_helpers.repo_delete_branch_path(team.path, repo.path, name)
    assert_equal "#{base}/branches/#{name}", path
    delete path
    assert_redirected_to "#{base}/branches"
    assert_equal I18n.t('repos.branches.delete_success', name:), flash[:notice]
    assert_nil repository.find_branch(name)
    assert repository.find_branch(repo.default_branch)
  end

  def test_a_protected_branch_cannot_be_deleted
    name = unique('itest-protected')
    # Through the service, so the Branch row the protection lives on exists
    created = Repos::Branches::CreateService.new(repo, administrator, branch_name: name, ref: repo.default_branch).call
    assert created.success?, created.message
    batch = Repos::Branches::BatchProtectService.new(repo, administrator, [ name ], { 'type' => 'protected' })
    batch.run_worker
    assert_equal 'protected', Repo.find(repo.id).effective_branch_protection_state(name)

    sign_in administrator
    delete "#{base}/branches/#{name}"
    assert_redirected_to "#{base}/branches"
    assert_equal I18n.t('repos.branches.errors.cannot_delete_protected'), flash[:alert]
    assert repository.find_branch(name)
  end

  # --- tags ----------------------------------------------------------------------

  def test_tag_list_and_web_tag_forms
    listed = unique('itest-listed')
    IntegrationTests::Fixtures.tag(repo, name: listed)
    name = unique('itest-web-tag')

    sign_in bob
    get "#{base}/tags"
    assert_response :success
    assert_includes response.body, listed

    get "#{base}/tags", params: { q: listed }
    assert_response :success
    assert_includes response.body, listed
    refute_includes response.body, name

    post "#{base}/tags", params: { tag_name: name, target: repo.default_branch, message: 'itest denied' }
    assert_response :forbidden
    assert_nil repository.find_tag(name)

    sign_in alice
    post "#{base}/tags", params: { tag_name: name, target: repo.default_branch, message: 'itest web tag' }
    assert_redirected_to "#{base}/tags"
    assert_equal I18n.t('repos.tags.create_success', name:), flash[:notice]
    tag = repository.find_tag(name)
    assert_equal repository.find_branch(repo.default_branch).target, tag.dereferenced_target.id
    assert_equal 'itest web tag', tag.message.strip

    post "#{base}/tags", params: { tag_name: name, target: repo.default_branch }
    assert flash[:alert].present?, 'a duplicate tag name is refused'

    sign_in bob
    patch "#{base}/tags/#{name}/message", params: { message: 'itest hijacked' }
    assert_response :forbidden

    sign_in alice
    patch "#{base}/tags/#{name}/message", params: { message: 'itest edited message' }
    assert_redirected_to "#{base}/tags"
    assert_equal I18n.t('repos.tags.update_success', name:), flash[:notice]
    assert_equal 'itest edited message', repository.find_tag(name).message.strip
  end

  # --- tag archives --------------------------------------------------------------

  def test_tag_archives_are_real_zip_and_tar_gz_files
    name = unique('itest-archive')
    IntegrationTests::Fixtures.tag(repo, name:)

    sign_in bob
    zip = download_archive(name, 'zip')
    assert_equal "PK\x03\x04".b, zip.byteslice(0, 4)
    entries = {}
    Zip::File.open_buffer(StringIO.new(zip)) do |file|
      file.each { |entry| entries[entry.name] = entry.get_input_stream.read if entry.file? }
    end
    assert_equal TAGGED_CONTENT, archive_entry(entries, 'docs/tagged.txt')

    tgz = download_archive(name, 'tar.gz')
    assert_equal "\x1f\x8b".b, tgz.byteslice(0, 2)
    entries = {}
    Gem::Package::TarReader.new(Zlib::GzipReader.new(StringIO.new(tgz))) do |tar|
      tar.each { |entry| entries[entry.full_name] = entry.read if entry.file? }
    end
    assert_equal TAGGED_CONTENT, archive_entry(entries, 'docs/tagged.txt')

    get "#{base}/tags/#{unique('itest-missing')}/archive", params: { fmt: 'zip' }
    assert_response :not_found

    sign_in IntegrationTests::Fixtures.create_user('itest-refs-outsider')
    get "#{base}/tags/#{name}/archive", params: { fmt: 'zip' }
    assert_response :not_found, 'a private repo is not revealed to non-members'
  end

  def test_tag_archive_upload_failure_returns_to_the_tag_list
    name = unique('itest-archive-failed')
    IntegrationTests::Fixtures.tag(repo, name:)
    sign_in bob

    # Archives are cached per commit: force a fresh upload, then fail it the
    # way upload reports a storage error (nil)
    stubs = { object_exists?: ->(*) { false }, upload: ->(*) { nil } }
    stubs.each_key { |m| MinioClient.alias_method(:"itest_#{m}", m) }
    stubs.each { |m, body| MinioClient.define_method(m, &body) }
    begin
      get "#{base}/tags/#{name}/archive", params: { fmt: 'zip' }
    ensure
      stubs.each_key do |m|
        MinioClient.alias_method(m, :"itest_#{m}")
        MinioClient.remove_method(:"itest_#{m}")
      end
    end
    assert_redirected_to "#{base}/tags"
    assert_equal I18n.t('repos.tags.archive_failed', name:), flash[:alert]
  end

  # --- releases ------------------------------------------------------------------

  def test_release_list_page
    release = IntegrationTests::Fixtures.release(repo, user: alice, title: unique('itest-listed-release'))

    sign_in bob
    get "#{base}/releases"
    assert_response :success
    assert_includes response.body, release.title
    assert_includes response.body, release.tag_version

    sign_in IntegrationTests::Fixtures.create_user('itest-refs-outsider')
    get "#{base}/releases"
    assert_response :not_found
  end

  private

  # Follows the redirect to the presigned MinIO URL and returns the bytes
  def download_archive(tag_name, fmt)
    get "#{base}/tags/#{tag_name}/archive", params: { fmt: }
    assert_response :redirect
    location = response.headers['Location']
    disposition = Rack::Utils.parse_query(URI(location).query)['response-content-disposition']
    assert_includes disposition, "#{repo.path_with_namespace.tr('/', '-')}-#{tag_name}.#{fmt}"

    stored = Net::HTTP.get_response(URI(location))
    assert_equal '200', stored.code, stored.body
    stored.body.b
  end

  # Archives nest everything under a "<repo>-<ref>/" prefix
  def archive_entry(entries, path)
    match = entries.keys.find { |key| key == path || key.end_with?("/#{path}") }
    assert match, "#{path} is not in the archive: #{entries.keys.inspect}"
    entries[match]
  end
end
