# frozen_string_literal: true

class Repository
  include Gitskiff::RepositoryCacheAdapter
  include PunditCan

  CACHED_METHODS = %i[exists? has_visible_content? default_branch]

  attr_accessor :raw_repository, :repo

  def initialize(repo)
    @repo = repo
    @raw_repository = GitObject::Repository.new(
      repo.storages,
      repo.disk_path,
      repo.gl_repository,
      repo.path_with_namespace)
  end

  def exists?
    raw_repository.exists?
  end
  cache_method_asymmetrically :exists?

  def empty?
    !has_visible_content?
  end

  def close
    @raw_repository.close
  end

  def create_file(user, path, content, **options)
    options[:actions] = [ { action: :create, file_path: path, content: } ]

    multi_action(user, **options)
  end

  def update_file(user, path, content, **options)
    previous_path = options.delete(:previous_path)
    action = previous_path && previous_path != path ? :move : :update
    infer_content = action == :move && content.nil?

    options[:actions] = [ { action:, file_path: path, previous_path:, content:, infer_content: } ]

    multi_action(user, **options)
  end

  def move_file(user, path, previous_path, **options)
    options[:actions] = [ { action: :move, file_path: path, previous_path:, infer_content: true } ]

    multi_action(user, **options)
  end

  def delete_file(user, path, **options)
    options[:actions] = [ { action: :delete, file_path: path } ]

    multi_action(user, **options)
  end

  def create_dir(user, path, **options)
    options[:actions] = [ { action: :create_dir, file_path: path } ]

    multi_action(user, **options)
  end

  def move_dir(user, path, previous_path, **options)
    options[:actions] = [ { action: :move_dir, file_path: path, previous_path: } ]

    multi_action(user, **options)
  end

  def delete_dir(user, path, **options)
    options[:actions] = [ { action: :delete_dir, file_path: path } ]

    multi_action(user, **options)
  end

  def multi_action(user, **options)
    start_repo = options.delete(:start_repo)
    remote_ip = options.delete(:remote_ip)
    is_webide = !!options.delete(:is_webide)
    validate_push_config = options.delete(:validate_push_config) || false

    if validate_push_config
      Repos::PushConfigs::ValidateCommitService.new(user, repo, options).perform!
    end

    if start_repo
      options[:start_repository] = start_repo.repository.raw_repository
    end

    with_post_receive(user, remote_ip, is_webide:) do
      raw_repository.multi_action(user, **options)
    end
  end

  # @param user [User]
  # @param submodule [String] the path to the submodule.
  # @param commit_sha [String] the object id of the submodule
  # @param message [String] the message updating the submodule.
  # @param branch [String] branch name, it must not have a "refs/heads/" prefix.
  # @param url [String] the URL of the new submodule’s origin repository
  # @param path [String] the path relative to the top-level directory of the Git working tree
  # @param is_delete [Boolean] the field only for delete action
  def update_submodule(user, submodule, commit_sha: nil, branch: nil, url: nil, path: nil, message: nil, action: :create, **options)
    remote_ip = options.delete(:remote_ip)
    validate_push_config = options.delete(:validate_push_config) || false

    if validate_push_config
      valid_options = {
        message:,
        author_email: user.email
      }
      Repos::PushConfigs::ValidateCommitService.new(user, repo, valid_options).perform!
    end
    with_post_receive(user, remote_ip) do
      raw_repository.update_submodule(
        user:,
        submodule:,
        commit_sha:,
        branch:,
        url:,
        path:,
        action:,
        message:
      )
    end
  end

  def with_post_receive(user, remote_ip, detail_action: nil, is_webide: false)
    branch_update = yield

    return unless branch_update&.valid?

    Git::PostReceiveJob.perform_later(
      repo.path_with_namespace,
      branch_update.oldrev || GitObject::BLANK_SHA,
      branch_update.newrev,
      branch_update.ref_name,
      "user-#{user.id}",
      remote_ip,
      'web_push',
      nil,
      detail_action:,
      is_webide:
    )

    repo.async_update_size

    branch_update.newrev
  end

  # @param user [User]
  # @param commit [Commit]
  # @param branch_name [String]
  # @param message [String]
  # @param start_branch_name [String]
  # @param start_repo [Repo]
  def revert(user, commit, branch_name, message, start_branch_name: nil, start_repo: repo, remote_ip: nil)
    with_post_receive(user, remote_ip) do
      raw_repository.revert(
        user:,
        commit: commit.raw,
        branch_name:,
        message:,
        start_branch_name:,
        start_repository: start_repo.repository.raw_repository
      )
    end
  end

  # @param user [User]
  # @param source_sha [String] commit sha
  # @param pull_request [PullRequest]
  # @param message [String]
  # @param remote_ip [String]
  def merge(user, source_sha, pull_request, message, remote_ip:)
    newrev = with_post_receive(user, remote_ip, detail_action: :merged_push) do
      raw_repository.merge(user, source_sha, pull_request.target_branch, message) do |commit_id|
        commit_id
      end
    end
    pull_request.merge_by_commit(user.id, newrev)
    newrev
  rescue GitObject::CommandError => e
    # conflict message: "2:merge: could not auto-merge due to conflicts"
    if e.message.include?('conflicts')
      raise GitObject::Repository::ConflictError, e.message
    end
    raise e
  end

  def rebase_remote(user, branch:, remote_repository:, remote_branch:, remote_ip:)
    source_branch = find_branch(branch)
    oldrev = source_branch.target
    ref_name = source_branch.canonical_name

    with_post_receive(user, remote_ip) do
      newrev = raw_repository.rebase_remote(
        user,
        branch:,
        branch_sha: oldrev,
        remote_repository:,
        remote_branch:)

      GitObject::OperationService::BranchUpdate.new(ref_name, oldrev, newrev, false, false)
    end
  end

  def rebase(user, pull_request, remote_ip:)
    newrev = with_post_receive(user, remote_ip, detail_action: :merged_push) do
      raw_repository.rebase(
        user,
        pull_request.id.to_s,
        target_branch: pull_request.target_branch,
        source_sha: pull_request.diff_refs.head_sha) do |commit_id|
        commit_id
      end
    end
    pull_request.merge_by_commit(user.id, newrev)
    newrev
  rescue GitObject::CommandError => e
    # conflict message: "2:merge: could not auto-merge due to conflicts"
    if e.message.include?('conflicts')
      raise GitObject::Repository::ConflictError, e.message
    end
    raise e
  end

  # @param user [User]
  # @param pull_request [PullRequest]
  # @param message [String]
  # @param remote_ip [String]
  def squash(user, pull_request, message, remote_ip:)
    with_post_receive(user, remote_ip, detail_action: :merged_push) do
      branch = find_branch(pull_request.target_branch)
      oldrev = branch.target
      ref_name = branch.canonical_name

      newrev = raw_repository.squash(
        user,
        start_sha: oldrev,
        end_sha:   pull_request.diff_refs.head_sha,
        author:    pull_request.author,
        message:)

      write_ref(ref_name, newrev, old_ref: oldrev)
      pull_request.merge_by_commit(user.id, newrev)
      GitObject::OperationService::BranchUpdate.new(ref_name, oldrev, newrev, false, false)
    end
  rescue GitObject::Repository::GitError => e
    # error: patch failed: README.en.md:1
    # Falling back to three-way merge...
    # Applied patch to \'README.en.md\' with conflicts.
    # U README.
    if e.message.start_with?('error: patch failed') && e.message.include?('with conflicts.')
      raise GitObject::Repository::ConflictError, e.message
    end
    raise e
  end

  def submodule_links
    @submodule_links ||= ::Gitskiff::SubmoduleLinks.new(self)
  end

  def blob_at(sha, path)
    blob = raw_repository.blob_at(sha, path)
    Blob.decorate(blob, repo)
  end

  # items is an Array like: [[oid, path], [oid1, path1]]
  def blobs_at(items, blob_size_limit: GitObject::Blob::MAX_DATA_DISPLAY_SIZE)
    return [] unless exists?

    raw_repository.batch_blobs(items, blob_size_limit:).map do |blob|
      Blob.decorate(blob, repo)
    end
  end

  def head_tree
    if head_commit
      @head_tree ||= tree(head_commit.id)
    end
  end

  def block_tree!(commit_id, path, result, sensitive_word = nil)
    Rails.cache.set("tree_check_word_#{self.repo.id}:#{commit_id.first(7)}:#{path}", sensitive_word) if sensitive_word.present?
    @block_blob_write ||= Rails.cache.hset("tree_check_#{self.repo.id}", "#{commit_id.first(7)}:#{path}", result)
  end

  # @param sha [Commit, String, GitObject::Commit]
  # @param path [String, nil]
  # @param recursive [Boolean]
  # @return [Tree]
  def tree(sha = 'HEAD', path = nil, recursive = false, pagination_params = { limit: Tree::MAX_ENTRIES_COUNT + 1 })
    Tree.new(self, sha, path, recursive, pagination_params)
  end

  def stats(commit_id = nil)
    Stats.new(self, commit_id)
  end

  # `ref` may be a branch / tag name or a commit id (Stats needs a commit id).
  def contributors(ref = nil)
    return [] if empty?

    commit_id = ref.presence && commit(ref)&.id
    return [] if ref.present? && commit_id.blank?

    stats(commit_id).authors
  rescue GitObject::Repository::InvalidRef, ArgumentError
    []
  end

  def list_last_commits_for_tree(sha, path, offset: 0, limit: 25)
    cache_key = [ 'repos', repo.id, 'logs', sha, path, offset, limit ]

    commits_hash = Rails.cache.fetch(cache_key, expires_in: 1.day) do
      result = {}
      raw_repository.list_last_commits_for_tree(sha, path, offset:, limit:).each do |key, val|
        path = Gitskiff::EncodingHelper.encode!(key)
        result[path] = {}
        GitObject::Commit::SERIALIZE_KEYS.each { |serialize_key| result[path][serialize_key] = val.send(serialize_key) }
      end
      result
    end

    commits_hash.each do |path, commit_hash|
      next unless commit_hash
      commits_hash[path] = Commit.new(GitObject::Commit.new(repo.repository.raw_repository, commit_hash))
    end
  end

  def list_lfs_for_tree(sha, tree, offset: 0, limit: 25)
    cache_key = [ 'repos', repo.id, 'lfs', sha, tree.ensured_path, offset, limit ]

    Rails.cache.fetch(cache_key, expires_in: 1.day) do
      result = {}
      return result if offset >= tree.entries.length

      blobs = tree.entries[offset..offset + limit].select(&:blob?)
      return result if blobs.length.zero?

      lfs_pointers = GitObject::Blob.batch_lfs_pointers(raw_repository, blobs.map(&:id))
      return result if lfs_pointers.length.zero?

      lfs_pointer_hash = lfs_pointers.each_with_object({}) do |lfs_pointer, hash|
        hash[lfs_pointer.id] = lfs_pointer
      end

      blobs.each do |entry|
        next unless lfs_pointer = lfs_pointer_hash[entry.id]
        result[entry.path] = {
          lfs: true,
          lfs_size: lfs_pointer.lfs_size,
          human_size: ActionController::Base.helpers.number_to_human_size(lfs_pointer.lfs_size, strip_insignificant_zeros: true)
        }
      end
      result
    end
  end

  def last_commit_for_path(sha, path)
    commit = raw_repository.last_commit_for_path(sha, path)
    Commit.new(commit, repo) if commit
  end

  def head_commit
    @head_commit ||= commit('HEAD')
  end

  def commit(id = 'HEAD')
    commit = raw_repository.commit(id)
    Commit.new(commit, repo) if commit
  end

  def commits(ref, path: nil, limit: nil, offset: nil, follow: false, skip_merges: false, after: nil, before: nil, author: nil, query: nil, all: false)
    options = {
      repo: raw_repository,
      ref:,
      path:,
      limit:,
      offset:,
      after:,
      before:,
      follow:,
      skip_merges:,
      author:,
      query:,
      all:
    }

    commits = GitObject::Commit.where(options)
    commits = Commit.decorate(commits, repo) if commits.present?
    commits
  end

  def commits_between(oldrev, newrev, pagination_params = {})
    commits = GitObject::Commit.between(raw_repository, oldrev, newrev, pagination_params)
    commits = Commit.decorate(commits) if commits.present?
    commits
  end

  def commits_by(oids:)
    return [] unless oids.present?

    commits = GitObject::Commit.batch_by_oid(raw_repository, oids)

    if commits.present?
      Commit.decorate(commits, repo)
    else
      []
    end
  end

  # @param base_ref [String]
  # @param head_ref [String]
  # @param straight [Boolean]
  def compare_refs(base_ref, head_ref, straight:)
    GitObject::Compare.new(raw_repository, base_ref, head_ref, straight:)
  end

  # @param source_repository [Repository]
  # @param source_branch [String]
  # @param local_ref [String] `refs/xxx`
  def fetch_source_branch!(source_repository, source_branch, local_ref, negotiation_tips: nil)
    raw_repository.fetch_source_branch!(source_repository.raw_repository, source_branch, local_ref, negotiation_tips:)
  end

  def ls_files(ref)
    return [] unless commit_id = commit(ref)&.id

    cache.fetch("ls_files:#{commit_id}") do
      raw_repository.ls_files(commit_id)
    end
  end

  # All tags
  # Cached in redis
  def ref_names
    branch_names + tags.map(&:name)
  end

  def tag_names
    @tag_names ||= Rails.cache.fetch(cache_key(:tag_names)) do
      raw_repository.tag_names(sort_by: 'updated_desc')
    end
  end

  def branch_names
    @branch_names ||= Rails.cache.fetch(cache_key(:branch_names)) do
      branch_names = raw_repository.branch_names(sort_by: 'updated_desc')
      first_branch = default_branch
      if branch_names.length > 1 && branch_names[0] != first_branch
        branch_names.unshift(first_branch) if branch_names.delete(first_branch)
      end
      branch_names
    end
  end

  # Branches containing +sha+, most recently updated first, capped at +limit+.
  # Uses the raw ordering (not branch_names), which pins the default branch first.
  def recent_branch_names_containing(sha, limit:)
    containing = raw_repository.branch_names_contains_sha(sha).to_set
    raw_repository.branch_names(sort_by: 'updated_desc').select { |name| containing.include?(name) }.first(limit)
  end

  def commit_count(ref = nil, options = {})
    commit_id = if ref
                  commit(ref)&.id
                else
                  head_commit&.id
                end

    return 0 unless commit_id

    commit_count_by_id(commit_id, options)
  end

  def commit_count_by_id(commit_id, options = {})
    GitObject.commit_id!(commit_id)

    options_sha = ::Digest::SHA1.hexdigest(options.sort.to_s)
    cache_key = "commit_count_by_id:#{commit_id}:#{options_sha}"

    value = cache.read(cache_key)
    return value if value && !value.zero?

    value = raw_repository.count_commits(options.merge(ref: commit_id))
    cache.write(cache_key, value) unless value.zero?
    value
  end

  def expire_cache(ref = nil)
    keys = []
    keys << cache_key(:size)

    Rails.cache.delete_multi(Array(keys))
  end

  def expire_tags_cache
    Rails.cache.delete_multi(Array(cache_key(:tag_names)))
    # Rails.cache.delete_matched("views/#{cache_key('@tags_view@')}*")
    # Rails.cache.delete_matched("views/#{cache_key('@ref_switch@')}*")
  end

  def expire_size_cache
    Rails.cache.delete_multi(Array(cache_key(:size)))
  end

  def expire_branches_cache
    Rails.cache.delete_multi(Array(cache_key(:branch_names)))
    @branches = nil
    @branch_names = nil
  end

  # Expires the cache(s) used to determine if a repository is empty or not.
  def expire_emptiness_caches
    expire_method_caches(%i[has_visible_content?])
    raw_repository.expire_has_local_branches_cache
  end

  def cache_key(type)
    [ @repo.id, type ].join(':')
  end

  def method_missing(m, *args, **kwargs, &block)
    raw_repository.send(m, *args, **kwargs, &block)
  end

  def respond_to_missing?(method, include_private = false)
    raw_repository.respond_to?(method, include_private) || super
  end

  def find_branch(name)
    raw_repository.find_branch(name)
  end

  def find_tag(name)
    tags.find { |tag| tag.name == name }
  end

  def tags_by(oids:)
    tags.select { |tag| oids.include?(tag.id) }
  end

  def add_tag(tag_name, user, target, message = nil)
    result = raw_repository.add_tag(tag_name, user:, target:, message:)
    expire_tags_cache
    @tags = nil
    result
  end

  def rm_tag(tag_name, user)
    result = raw_repository.rm_tag(tag_name, user:)
    expire_tags_cache
    @tags = nil
    result
  end

  def add_branch(branch_name, user, target)
    result = raw_repository.add_branch(branch_name, user:, target:)
    expire_branches_cache
    @branches = nil
    result
  end

  def rm_branch(branch_name, user)
    result = raw_repository.rm_branch(branch_name, user:)
    expire_branches_cache
    @branches = nil
    result
  end

  def branches_with_pagination_sort(sort_by, pagination_params = nil)
    raw_repository.local_branches(
      sort_by:,
      pagination_params:
    )
  end

  def branches
    @branches ||= raw_repository.local_branches(sort_by: 'updated_desc')
  end

  def branches_sorted_by(value)
    sort_tags_or_branches(branches, value)
  end

  def branches_sorted_by_default_and(value)
    branches = branches_sorted_by(value)

    if branches.first && branches.first.name != @repo.default_branch
      default_branches, branches = branches.partition { |branch| branch.name == @repo.default_branch }
      default_branches.any? && branches.unshift(*default_branches)
    end

    branches
  end

  def tags_sorted_by(value)
    sort_tags_or_branches(tags, value)
  end

  def tags
    @tags ||= raw_repository.tags(sort_by: 'updated_desc').reject do |tag|
      tag.dereferenced_target.nil?
    end
  end

  delegate :has_visible_content?, to: :raw_repository
  cache_method_asymmetrically :has_visible_content?

  delegate :default_branch, to: :raw_repository
  cache_method_asymmetrically :default_branch

  def set_default_branch(branch_name)
    raw_repository.set_default_branch(branch_name)
    expire_default_branch_cache
  end

  def too_many_commits?(commit_id)
    commit_count_by_id(commit_id) > Commit::LIMIT_COMMITS
  end

  def languages_with_color
    languages = raw_repository.languages
    return [] if languages.blank?

    remain_percent = 100.0
    lang_stats = []

    languages.each_with_index do |language, index|
      break if index >= 5
      break if language[:percent] == 0

      remain_percent -=  language[:percent]
      lang_stats << language
    end

    if remain_percent > 0 && lang_stats.length < languages.length
      lang_stats << {
        language: 'Other',
        color:    '#EDEDED',
        percent:  remain_percent.round(1)
      }
    else
      lang_stats.first[:percent] = (lang_stats.first[:percent] + remain_percent).round(1)
      lang_stats.sort_by! { |lang_stat| -lang_stat[:percent] }
    end

    lang_stats
  end

  def cached_methods
    CACHED_METHODS
  end

  def expire_exists_cache
    expire_method_caches(%i[exists?])
    expire_emptiness_caches
  end

  def expire_default_branch_cache
    expire_method_caches(%i[default_branch])
  end

  def packagist
    @packagist ||= head_tree&.composer_json
  end

  def packagist_name
    return @packagist_name if defined?(@packagist_name)

    return unless packagist

    composer = JSON.parse(packagist.data)
    return if composer.blank?

    @packagist_name = composer.fetch('name')
  rescue JSON::ParserError, KeyError => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__} failed: #{e.message}"

    nil
  end

  def packagist_url
    return unless packagist_name

    "https://packagist.org/packages/#{packagist_name}"
  end

  def diverging_commit_counts(from, to)
    cache.fetch("diverging_commit_counts:#{repo.id}:#{from}:#{to}") do
      raw_repository.diverging_commit_count(from, to)
    end
  rescue => e
    # use sentry here
    [ 0, 0 ]
  end

  private

  def cache
    @cache ||= Gitskiff::RepositoryCache.new(self)
  end

  def request_store_cache
    @request_store_cache ||= Gitskiff::RepositoryCache.new(self, backend: Gitskiff::SafeRequestStore)
  end

  def sort_tags_or_branches(target, sort_by)
    case sort_by
    when 'name_asc'
      target.sort { |a, b| a.name <=> b.name }
    when 'name_desc'
      target.sort { |a, b| b.name <=> a.name }
    when 'updated_asc'
      target.reverse
    when 'updated_desc'
      target
    else
      target
    end
  end
end
