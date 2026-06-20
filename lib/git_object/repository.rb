# frozen_string_literal: true

require 'tempfile'
require 'forwardable'
require 'rubygems/package'

module GitObject
  ArchivingError = Class.new(StandardError)
  NetworkError = Class.new(StandardError)
  UnknownError = Class.new(StandardError)
  AccountError = Class.new(StandardError)

  class Repository
    include GitObject::RepositoryMirroring
    include GitObject::WrapsGitalyErrors
    include Gitskiff::Utils::StrongMemoize
    include Gitskiff::PathAdapter

    SEARCH_CONTEXT_LINES = 3
    REV_LIST_COMMIT_LIMIT = 2_000
    GITALY_INTERNAL_URL = 'ssh://gitaly/internal.git'
    EMPTY_REPOSITORY_CHECKSUM = '0000000000000000000000000000000000000000'

    NoRepository = Class.new(StandardError)
    InvalidRepository = Class.new(StandardError)
    InvalidBlobName = Class.new(StandardError)
    InvalidRef = Class.new(StandardError)
    GitError = Class.new(StandardError)
    DeleteBranchError = Class.new(StandardError)
    TagExistsError = Class.new(StandardError)
    ChecksumError = Class.new(StandardError)
    CreateTreeError = Class.new(StandardError)
    ConflictError = Class.new(StandardError)
    # TODO gitaly todo
    # class CreateTreeError < StandardError
    #   attr_reader :error_code

    #   def initialize(error_code)
    #     super(self.class.name)

    #     # The value coming from Gitaly is an uppercase String (e.g., "EMPTY")
    #     @error_code = error_code.downcase.to_sym
    #   end
    # end

    # Directory name of repo
    attr_reader :name

    # Relative path of repo
    attr_reader :relative_path

    attr_reader :storage, :gl_repository, :relative_path, :gl_repo_path

    # This remote name has to be stable for all types of repositories that
    # can join an object pool. If it's structure ever changes, a migration
    # has to be performed on the object pools to update the remote names.
    # Else the pool can't be updated anymore and is left in an inconsistent
    # state.
    alias_method :object_pool_remote_name, :gl_repository

    # Gitaly-ruby uses a different initializer.
    # gl_repository: repo-id, code-id, wiki_info-id
    # gl_repo_path: gitskiff/gitskiff
    def initialize(storage, relative_path, gl_repository = nil, gl_repo_path = nil)
      @storage = storage
      @relative_path = relative_path
      @gl_repository = gl_repository
      @gl_repo_path = gl_repo_path || relative_path

      @name = @relative_path.split('/').last
    end

    def to_s
      "<#{self.class.name}: #{self.gl_repo_path}>"
    end

    def as_json(options = nil)
      {
        klass: self.class.name,
        storage:,
        relative_path:,
        gl_repository:,
        gl_repo_path:
      }
    end

    def gitaly_metadata
      metadata = GitalyClient.connection_data(storage).symbolize_keys
      metadata.merge(gitaly_repository.to_h)
    end

    def ==(other)
      other.is_a?(self.class) && [ storage, relative_path ] == [ other.storage, other.relative_path ]
    end

    alias_method :eql?, :==

    def hash
      [ self.class, storage, relative_path ].hash
    end

    # This method will be removed when Gitaly reaches v1.1.
    def path
      File.join(
        Gitskiff.config.gitskiff.repos_path, "#{relative_path}.git"
      )
    end

    # Default branch in the repository
    def root_ref
      ref = gitaly_ref_client.default_branch_name
      return ref if ref.present?

      # try set HEAD, when the branch HEAD points to does not exist
      branches = branch_names
      return if branches.blank?

      default_branch = branches.first
      write_ref('HEAD', "refs/heads/#{default_branch}")
      default_branch
    rescue GRPC::NotFound => e
      raise NoRepository, e.message
    rescue GRPC::Unknown => e
      raise GitObject::CommandError, e.message
    end

    alias_method :default_branch, :root_ref

    def exists?
      gitaly_repository_client.exists?
    end

    alias_method :repo_exist?, :exists?

    def create_repository(initial_branch = GitObject::DEFAULT_BRANCH_NAME)
      wrapped_gitaly_errors do
        gitaly_repository_client.create_repository(initial_branch)
      end
      Gitskiff::StorageLogger.info({ **self.as_json, method: __method__ })
      self
    end

    # Returns an Array of branch names
    # sorted by name ASC
    def branch_names(sort_by: nil)
      refs = list_refs([ GitObject::BRANCH_REF_PREFIX ], sort_by:)

      refs.map { |ref| Gitskiff::Git.branch_name(ref.name) }
    end

    # Returns an Array of Branches
    def branches
      wrapped_gitaly_errors do
        # gitaly_ref_client.branches
        gitaly_ref_client.local_branches
      end
    end

    # Directly find a branch with a simple name (e.g. master)
    #
    def find_branch(name)
      wrapped_gitaly_errors do
        gitaly_ref_client.find_branch(name)
      end
    end

    def local_branches(sort_by: nil, pagination_params: nil)
      wrapped_gitaly_errors do
        gitaly_ref_client.local_branches(sort_by:, pagination_params:)
      end
    end

    # Returns the number of valid branches
    def branch_count
      wrapped_gitaly_errors do
        gitaly_ref_client.count_branch_names
      end
    end

    def rename(new_relative_path)
      wrapped_gitaly_errors do
        gitaly_repository_client.rename(new_relative_path)
      end
      Gitskiff::StorageLogger.info({ **self.as_json, method: __method__, new_relative_path: })
    end

    def remove
      rename(trash_path + '.del')
    rescue Exception => e
      Gitskiff::AppLogger.error "#{self.inspect}##{__method__}: #{e}."
    end

    def remove_by_trans
      rename(trash_path + '.trans')
    rescue Exception => e
      Gitskiff::AppLogger.error "#{self.inspect}##{__method__}: #{e}."
    end

    def replicate(source_repository)
      wrapped_gitaly_errors do
        gitaly_repository_client.replicate(source_repository)
      end
    end

    def expire_has_local_branches_cache
      clear_memoization(:has_local_branches)
    end

    def has_local_branches?
      strong_memoize(:has_local_branches) do
        uncached_has_local_branches?
      end
    rescue GitObject::Repository::NoRepository
      false
    end

    # Git repository can contains some hidden refs like:
    #   /refs/notes/*
    #   /refs/git-as-svn/*
    #   /refs/pulls/*
    # This refs by default not visible in repo page and not cloned to client side.
    alias_method :has_visible_content?, :has_local_branches?

    # Returns the number of valid tags
    def tag_count
      wrapped_gitaly_errors do
        gitaly_ref_client.count_tag_names
      end
    end

    # Returns an Array of tag names
    def tag_names(sort_by: nil)
      refs = list_refs([ GitObject::TAG_REF_PREFIX ], sort_by:)

      refs.map { |ref| Gitskiff::Git.tag_name(ref.name) }
    end

    # Returns an Array of Tags
    #
    def tags(sort_by: nil, pagination_params: nil)
      wrapped_gitaly_errors do
        gitaly_ref_client.tags(sort_by:, pagination_params:)
      end
    end

    # Returns true if the given ref name exists
    #
    # Ref names must start with `refs/`.
    def ref_exists?(ref_name)
      wrapped_gitaly_errors do
        gitaly_ref_exists?(ref_name)
      end
    end

    # Returns true if the given tag exists
    #
    # name - The name of the tag as a String.
    def tag_exists?(name)
      wrapped_gitaly_errors do
        gitaly_ref_exists?("refs/tags/#{name}")
      end
    end

    # Returns true if the given branch exists
    #
    # name - The name of the branch as a String.
    def branch_exists?(name)
      wrapped_gitaly_errors do
        gitaly_ref_exists?("refs/heads/#{name}")
      end
    end

    # Returns an Array of branch and tag names
    def ref_names
      branch_names + tag_names
    end

    def delete_all_refs_except(prefixes)
      wrapped_gitaly_errors do
        gitaly_ref_client.delete_refs(except_with_prefixes: prefixes)
      end
    end

    def archive(commit_id, prefix, format, expected_path = nil)
      archived_path = archive_path(commit_id, format, expected_path)
      archiving_path  = archived_path + '.archiving'

      return archived_path if File.exist?(archived_path)

      archived_dir = File.dirname(archived_path)
      FileUtils.mkdir_p(archived_dir) unless Dir.exist?(archived_dir)

      wrapped_gitaly_errors do
        gitaly_repository_client.archive(commit_id, prefix, format, expected_path, archiving_path)
        FileUtils.move(archiving_path, archived_path)
      end

      archived_path
    end

    def archive_path(commit_id, format, expected_path = nil)
      file_path = expected_path.blank? ? "#{commit_id}.#{format}" : "#{commit_id}.#{format}-#{Digest::MD5.hexdigest(expected_path)}"
      Rails.root.join('tmp', 'repositories', relative_path, file_path).to_s
    end

    # Return repo size in megabytes
    def size
      size = gitaly_repository_client.repository_size

      (size.to_f / 1024).round(2)
    end

    # Return git object directory size in bytes
    def object_directory_size
      gitaly_repository_client.get_object_directory_size.to_f * 1024
    end

    def authors(ref)
      wrapped_gitaly_errors do
        gitaly_commit_client.get_info_by_short_log(ref, :author)
      end
    end

    def committers(ref)
      wrapped_gitaly_errors do
        gitaly_commit_client.get_info_by_short_log(ref, :committer)
      end
    end

    # Build an array of commits.
    #
    # Usage.
    #   repo.log(
    #     ref: 'master',
    #     path: 'app/models',
    #     limit: 10,
    #     offset: 5,
    #     after: Time.new(2016, 4, 21, 14, 32, 10)
    #   )
    def log(options)
      default_options = {
        limit: 10,
        offset: 0,
        path: nil,
        author: nil,
        follow: false,
        skip_merges: false,
        after: nil,
        before: nil,
        all: false,
        literal_pathspec: true,
        query: nil
      }

      options = default_options.merge(options)
      options[:offset] ||= 0

      limit = options[:limit]
      if limit == 0 || !limit.is_a?(Integer)
        raise ArgumentError, "invalid Repository#log limit: #{limit.inspect}"
      end

      options[:author] = Array(options[:author])

      wrapped_gitaly_errors do
        gitaly_commit_client.find_commits(options)
      end
    end

    def new_commits(newrev)
      wrapped_gitaly_errors do
        gitaly_commit_client.list_new_commits(newrev)
      end
    end

    def new_blobs(newrevs, dynamic_timeout: nil)
      newrevs = Array.wrap(newrevs).reject { |rev| rev.blank? || rev == ::GitObject::BLANK_SHA }
      return [] if newrevs.empty?

      newrevs = newrevs.uniq.sort

      @new_blobs ||= Hash.new do |h, revs|
        h[revs] = blobs([ '--not', '--all', '--not' ] + newrevs, with_paths: true, dynamic_timeout:)
      end

      @new_blobs[newrevs]
    end

    # List blobs reachable via a set of revisions. Supports the
    # pseudo-revisions `--not` and `--all`. Uses the minimum of
    # GitalyClient.medium_timeout and dynamic timeout if the dynamic
    # timeout is set, otherwise it'll always use the medium timeout.
    def blobs(revisions, with_paths: false, dynamic_timeout: nil)
      revisions = revisions.reject { |rev| rev.blank? || rev == ::GitObject::BLANK_SHA }

      return [] if revisions.blank?

      wrapped_gitaly_errors do
        gitaly_blob_client.list_blobs(revisions, limit: REV_LIST_COMMIT_LIMIT,
                                      with_paths:, dynamic_timeout:)
      end
    end

    def count_commits(options)
      options = process_count_commits_options(options.dup)

      wrapped_gitaly_errors do
        if options[:left_right]
          from = options[:from]
          to = options[:to]

          right_count = gitaly_commit_client
            .commit_count("#{from}..#{to}", options)
          left_count = gitaly_commit_client
            .commit_count("#{to}..#{from}", options)

          [ left_count, right_count ]
        else
          options[:literal_pathspec] = true
          gitaly_commit_client.commit_count(options[:ref], options)
        end
      end
    end

    # Counts the amount of commits between `from` and `to`.
    def count_commits_between(from, to, options = {})
      count_commits(from:, to:, **options)
    end

    # old_rev and new_rev are commit ID's
    # the result of this method is an array of GitObject::RawDiffChange
    def raw_changes_between(old_rev, new_rev)
      @raw_changes_between ||= {}

      @raw_changes_between[[ old_rev, new_rev ]] ||=
        begin
          return [] if new_rev.blank? || new_rev == GitObject::BLANK_SHA

          wrapped_gitaly_errors do
            gitaly_repository_client.raw_changes_between(old_rev, new_rev)
              .each_with_object([]) do |msg, arr|
              msg.raw_changes.each { |change| arr << ::GitObject::RawDiffChange.new(change) }
            end
          end
        end
    rescue ArgumentError => e
      raise GitObject::Repository::GitError, e
    end

    # Returns the SHA of the most recent common ancestor of +from+ and +to+
    def merge_base(*commits)
      wrapped_gitaly_errors do
        gitaly_repository_client.find_merge_base(*commits)
      end
    end

    # Returns true is +from+ is direct ancestor to +to+, otherwise false
    def ancestor?(from, to)
      gitaly_commit_client.ancestor?(from, to)
    end

    def merged_branch_names(branch_names = [])
      return [] unless root_ref

      root_sha = find_branch(root_ref)&.target

      return [] unless root_sha

      branches = wrapped_gitaly_errors do
        gitaly_merged_branch_names(branch_names, root_sha)
      end

      Set.new(branches)
    end

    # Return an array of Diff objects that represent the diff
    # between +from+ and +to+.  See Diff::filter_diff_options for the allowed
    # diff options.  The +options+ hash can also include :break_rewrites to
    # split larger rewrites into delete/add pairs.
    def diff(from, to, options = {}, *paths)
      iterator = gitaly_commit_client.diff(from, to, options.merge(paths:))

      GitObject::DiffCollection.new(iterator, options)
    end

    def diff_deltas(left_id, right_id)
      wrapped_gitaly_errors do
        gitaly_commit_client.diff_deltas(left_id, right_id)
      end
    end

    def diff_stats(left_id, right_id)
      if [ left_id, right_id ].any? { |ref| ref.blank? || Gitskiff::Git.blank_ref?(ref) }
        return empty_diff_stats
      end

      stats = wrapped_gitaly_errors do
        gitaly_commit_client.diff_stats(left_id, right_id)
      end

      GitObject::DiffStatsCollection.new(stats)
    rescue CommandError, TypeError
      empty_diff_stats
    end

    def find_changed_paths(commits)
      processed_commits = commits.reject { |ref| ref.blank? || Gitskiff::Git.blank_ref?(ref) }

      return [] if processed_commits.empty?

      wrapped_gitaly_errors do
        gitaly_commit_client.find_changed_paths(processed_commits)
      end
    rescue CommandError, TypeError, NoRepository
      []
    end

    # Get refs hash which key is the commit id
    # and value is a GitObject::Tag or GitObject::Branch
    # Note that both inherit from GitObject::Ref
    def refs_hash(censor: false)
      return @refs_hash if @refs_hash

      @refs_hash = Hash.new { |h, k| h[k] = [] }

      (tags + branches).each do |ref|
        next unless ref.target && ref.name && ref.dereferenced_target&.id

        @refs_hash[ref.dereferenced_target.id] << ref.name
      end

      @refs_hash
    end

    # Returns url for submodule
    #
    # Ex.
    #   @repository.submodule_url_for('master', 'rack')
    #   # => git@localhost:rack.git
    #
    def submodule_url_for(ref, path)
      wrapped_gitaly_errors do
        gitaly_submodule_url_for(ref, path)
      end
    end

    # Returns path to url mappings for submodules
    #
    # Ex.
    #   @repository.submodule_urls_for('master')
    #   # => { 'rack' => 'git@localhost:rack.git' }
    #
    def submodule_urls_for(ref)
      wrapped_gitaly_errors do
        gitaly_submodule_urls_for(ref)
      end
    end

    # Return total commits count accessible from passed ref
    def commit_count(ref, options = {})
      options[:literal_pathspec] = true
      wrapped_gitaly_errors do
        gitaly_commit_client.commit_count(ref, options)
      end
    end

    # Return total diverging commits count
    def diverging_commit_count(from, to, max_count: 0)
      wrapped_gitaly_errors do
        gitaly_commit_client.diverging_commit_count(from, to, max_count:)
      end
    end

    # Mimic the `git clean` command and recursively delete untracked files.
    # Valid keys that can be passed in the +options+ hash are:
    #
    # :d - Remove untracked directories
    # :f - Remove untracked directories that are managed by a different
    #      repository
    # :x - Remove ignored files
    #
    # The value in +options+ must evaluate to true for an option to take
    # effect.
    #
    # Examples:
    #
    #   repo.clean(d: true, f: true) # Enable the -d and -f options
    #
    #   repo.clean(d: false, x: true) # -x is enabled, -d is not
    # def clean(options = {})
    #   strategies = [:remove_untracked]
    #   strategies.push(:force) if options[:f]
    #   strategies.push(:remove_ignored) if options[:x]

    #   # TODO: implement this method
    # end

    # @exception ArgumentError, GitObject::Repository::GitError
    def set_default_branch(branch_name)
      raise ArgumentError, "branch '#{branch_name}' not exist" unless branch_names.include?(branch_name)

      write_ref('HEAD', "refs/heads/#{branch_name}")
    end

    def add_branch(branch_name, user:, target:)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_create_branch(branch_name, user, target)
      end
    end

    def add_tag(tag_name, user:, target:, message: nil)
      wrapped_gitaly_errors do
        gitaly_operation_client.add_tag(tag_name, user, target, message)
      end
    end

    def update_branch(branch_name, user:, newrev:, oldrev:)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_update_branch(branch_name, user, newrev, oldrev)
      end
    end

    def rm_branch(branch_name, user:)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_delete_branch(branch_name, user)
      end
    end

    def rm_tag(tag_name, user:)
      wrapped_gitaly_errors do
        gitaly_operation_client.rm_tag(tag_name, user)
      end
    end

    def find_tag(name)
      tags.find { |tag| tag.name == name }
    end

    def merge_to_ref(user, **kwargs)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_merge_to_ref(user, **kwargs)
      end
    end

    def merge(user, source_sha, target_branch, message, &block)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_merge_branch(user, source_sha, target_branch, message, &block)
      end
    end

    def ff_merge(user, source_sha, target_branch)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_ff_branch(user, source_sha, target_branch)
      end
    end

    def revert(user:, commit:, branch_name:, message:, start_branch_name:, start_repository:, dry_run: false)
      args = {
        user:,
        commit:,
        branch_name:,
        message:,
        start_branch_name:,
        start_repository:,
        dry_run:
      }

      wrapped_gitaly_errors do
        gitaly_operation_client.user_revert(**args)
      end
    end

    def cherry_pick(user:, commit:, branch_name:, message:, start_branch_name:, start_repository:, dry_run: false)
      args = {
        user:,
        commit:,
        branch_name:,
        message:,
        start_branch_name:,
        start_repository:,
        dry_run:
      }

      wrapped_gitaly_errors do
        gitaly_operation_client.user_cherry_pick(**args)
      end
    end

    def update_submodule(user:, submodule:, commit_sha:, branch:, url:, path:, action:, message:)
      args = {
        user:,
        submodule:,
        commit_sha:,
        branch:,
        url:,
        path:,
        action:,
        message:
      }

      wrapped_gitaly_errors do
        gitaly_operation_client.user_update_submodule(**args)
      end
    end

    # Delete the specified branch from the repository
    # Note: No Git hooks are executed for this action
    def delete_branch(branch_name)
      write_ref(branch_name, GitObject::BLANK_SHA)
    rescue CommandError => e
      raise DeleteBranchError, e
    end

    def delete_refs(*ref_names)
      wrapped_gitaly_errors do
        gitaly_delete_refs(*ref_names)
      end
    end

    # Create a new branch named **ref+ based on **stat_point+, HEAD by default
    # Note: No Git hooks are executed for this action
    #
    # Examples:
    #   create_branch("feature")
    #   create_branch("other-feature", "master")
    def create_branch(ref, start_point = 'HEAD')
      write_ref(ref, start_point)
    end

    def find_remote_root_ref(remote_url, authorization = nil)
      return unless remote_url.present?

      wrapped_gitaly_errors do
        gitaly_remote_client.find_remote_root_ref(remote_url, authorization)
      end
    end

    # Returns result like "git ls-files" , recursive and full file path
    #
    # Ex.
    #   repo.ls_files('master')
    #
    def ls_files(ref)
      gitaly_commit_client.ls_files(ref)
    end

    def ls_tree(ref, long: true, recursive: true, trees: true, max_count: 0)
      wrapped_gitaly_errors do
        gitaly_commit_client.ls_tree(ref, long:, recursive:, trees:, max_count:)
      end
    end

    def copy_gitattributes(ref)
      wrapped_gitaly_errors do
        gitaly_repository_client.apply_gitattributes(ref)
      end
    end

    def info_attributes
      return @info_attributes if @info_attributes

      content = gitaly_repository_client.info_attributes
      @info_attributes = AttributesParser.new(content)
    end

    # Returns the Git attributes for the given file path.
    #
    # See `GitObject::Attributes` for more information.
    def attributes(path)
      info_attributes.attributes(path)
    end

    def gitattribute(path, name)
      attributes(path)[name]
    end

    # Returns parsed .gitattributes for a given ref
    #
    # This only parses the root .gitattributes file,
    # it does not traverse subfolders to find additional .gitattributes files
    #
    # This method is around 30 times slower than `attributes`, which uses
    # `$GIT_DIR/info/attributes`. Consider caching AttributesAtRefParser
    # and reusing that for multiple calls instead of this method.
    def attributes_at(ref)
      AttributesAtRefParser.new(self, ref)
    end

    def languages(ref = nil)
      wrapped_gitaly_errors do
        gitaly_commit_client.languages(ref)
      end
    end

    def lines(ref = nil, limit: 1.megabyte)
      wrapped_gitaly_errors do
        gitaly_commit_client.lines(ref, limit)
      end
    end

    def license
      wrapped_gitaly_errors do
        gitaly_repository_client.license
      end
    end

    def fetch_source_branch!(source_repository, source_branch, local_ref, negotiation_tips: nil)
      wrapped_gitaly_errors do
        gitaly_repository_client.fetch_source_branch(source_repository, source_branch, local_ref, negotiation_tips:)
      end
    end

    def compare_source_branch(target_branch_name, source_repository, source_branch_name, straight:)
      CrossRepoComparer
        .new(self, source_repository)
        .compare(target_branch_name, source_branch_name, straight:)
    end

    def write_ref(ref_path, ref, old_ref: nil)
      ref_path = "#{GitObject::BRANCH_REF_PREFIX}#{ref_path}" unless ref_path.start_with?('refs/') || ref_path == 'HEAD'

      wrapped_gitaly_errors do
        gitaly_repository_client.write_ref(ref_path, ref, old_ref)
      end
    end

    # peel_tags slows down the request by a factor of 3-4
    def list_refs(patterns = [ GitObject::BRANCH_REF_PREFIX ], sort_by: nil)
      wrapped_gitaly_errors do
        gitaly_ref_client.list_refs(patterns, sort_by:)
      end
    end

    # Refactoring aid; allows us to copy code from app/models/repository.rb
    def commit(ref = 'HEAD')
      GitObject::Commit.find(self, ref)
    end

    def empty?
      !has_visible_content?
    end

    # Fetch remote for repository
    #
    # url - URL of the remote to fetch.
    # refmaps - if url is given, determines which references should get fetched where
    # ssh_auth - SSH known_hosts data and a private key to use for public-key authentication
    # forced - should we use --force flag?
    # no_tags - should we use --no-tags flag?
    # prune - should we use --prune flag?
    # check_refs_changed - should we ask gitaly to calculate whether any refs changed?
    def fetch_remote(url, refmaps: nil, ssh_auth: nil, forced: true, no_tags: false, prune: false, check_refs_changed: false, timeout: 1800)
      wrapped_gitaly_errors do
        gitaly_repository_client.fetch_remote(
          url,
          refmaps: refmaps || [ :heads, :tags ],
          ssh_auth:,
          forced:,
          no_tags:,
          prune:,
          check_refs_changed:,
          timeout:
        )
      end
    end

    # Fetch internal for repository
    #
    # refmaps - if url is given, determines which references should get fetched where
    # forced - should we use --force flag?
    # no_tags - should we use --no-tags flag?
    # prune - should we use --prune flag?
    # check_refs_changed - should we ask gitaly to calculate whether any refs changed?
    def fetch_internal(source_repository, refmaps: nil, forced: true, no_tags: false, prune: false, check_refs_changed: false, timeout: 1800)
      wrapped_gitaly_errors do
        gitaly_repository_client.fetch_internal(
          source_repository,
          refmaps: refmaps || [ :heads, :tags ],
          forced:,
          no_tags:,
          prune:,
          check_refs_changed:,
          timeout:
        )
      end
    end

    def fork_repository(source_repository)
      wrapped_gitaly_errors do
        gitaly_repository_client.fork_repository(source_repository)
      end
      Gitskiff::StorageLogger.info({ **self.as_json, method: __method__ })
    end

    def import_repository(url, http_authorization_header: '', mirror: false)
      raise ArgumentError, "don't use disk paths with import_repository: #{url.inspect}" if url.start_with?('.', '/')

      wrapped_gitaly_errors do
        gitaly_repository_client.import_repository(url, http_authorization_header:, mirror:)
      end
      Gitskiff::StorageLogger.info({ **self.as_json, method: __method__ })
    end

    def tree(sha = 'HEAD', path = nil, recursive = false, pagination_params = nil)
      sha = sha.try(:id) || sha.try(:oid) unless sha.is_a?(String)
      GitObject::Tree.where(self, sha, path, recursive, pagination_params)
    end

    def blob_at(sha, path)
      sha = sha.try(:id) || sha.try(:oid) unless sha.is_a?(String)
      GitObject::Blob.find(self, sha, path) unless Gitskiff::Git.blank_ref?(sha)
    end

    # sha: blob sha
    def blob_raw(sha)
      GitObject::Blob.raw(self, sha) unless Gitskiff::Git.blank_ref?(sha)
    end

    def all_lfs_pointers(limit = 64)
      gitaly_blob_client.get_all_lfs_pointers(limit)
    end

    # Items should be of format [[commit_id, path], [commit_id1, path1]]
    def batch_blobs(items, blob_size_limit: GitObject::Blob::MAX_DATA_DISPLAY_SIZE)
      GitObject::Blob.batch(self, items, blob_size_limit:)
    end

    def fsck
      msg, status = gitaly_repository_client.fsck

      raise GitError, "Could not fsck repository: #{msg}" unless status == 0
    end

    def optimize_repository
      wrapped_gitaly_errors do
        gitaly_repository_client.optimize_repository
      end
    end

    def garbage_collect(create_bitmap, prune_expire: 30.minutes.ago.iso8601, return_op: false)
      wrapped_gitaly_errors do
        gitaly_repository_client.garbage_collect(create_bitmap, prune_expire:, return_op:)
      end
    end

    def create_from_bundle(bundle_path)
      # It's important to check that the linked-to file is actually a valid
      # .bundle file as it is passed to `git clone`, which may otherwise
      # interpret it as a pointer to another repository
      ::GitObject::BundleFile.check!(bundle_path)

      gitaly_repository_client.create_from_bundle(bundle_path)
    end

    def create_from_snapshot(url, auth)
      gitaly_repository_client.create_from_snapshot(url, auth)
    end

    def rebase_remote(user, branch:, branch_sha:, remote_repository:, remote_branch:, push_options: [], &block)
      wrapped_gitaly_errors do
        gitaly_operation_client.rebase_remote(
          user,
          branch:,
          branch_sha:,
          remote_repository:,
          remote_branch:,
          push_options:,
          &block
        )
      end
    end

    def rebase(user, rebase_id, target_branch:, source_sha:, &block)
      wrapped_gitaly_errors do
        gitaly_operation_client.rebase(
          user,
          rebase_id,
          target_branch:,
          source_sha:,
          &block
        )
      end
    end

    def squash(user, start_sha:, end_sha:, author:, message:)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_squash(user, start_sha, end_sha, author, message)
      end
    end

    def bundle_to_disk(save_path)
      wrapped_gitaly_errors do
        gitaly_repository_client.create_bundle(save_path)
      end

      true
    end

    # rubocop:disable Metrics/ParameterLists
    def multi_action(
      user, ref_name:, message:, actions:,
      author_email: nil, author_name: nil,
      start_branch_name: nil, start_sha: nil, start_repository: self,
      force: false)
      unless ref_name.start_with?(GitObject::BRANCH_REF_PREFIX, GitObject::PULL_REF_PREFIX)
        raise GitObject::Repository::InvalidRef, "invalid ref_name: #{ref_name}"
      end

      wrapped_gitaly_errors do
        gitaly_operation_client.user_commit_files(user, ref_name,
            message, actions, author_email, author_name,
            start_branch_name, start_repository, force, start_sha)
      end
    end
    # rubocop:enable Metrics/ParameterLists

    def rewrite_commit(user, commit_id:, ref_name:, message:, action: :default)
      wrapped_gitaly_errors do
        gitaly_operation_client.user_rewrite_commit(user, commit_id, ref_name, message, action)
      end
    end

    def set_full_path(full_path:)
      return unless full_path.present?

      # This guard avoids Gitaly log/error spam
      raise NoRepository, 'repository does not exist' unless exists?

      gitaly_repository_client.set_full_path(full_path)
    end

    def set_config(entries)
      wrapped_gitaly_errors do
        gitaly_repository_client.set_config(entries)
      end
    end

    def delete_config(*keys)
      wrapped_gitaly_errors do
        gitaly_repository_client.delete_config(keys)
      end
    end

    def disconnect_alternates
      wrapped_gitaly_errors do
        gitaly_repository_client.disconnect_alternates
      end
    end

    def gitaly_repository
      GitalyClient::Util.repository(@storage, @relative_path, @gl_repository, @gl_repo_path)
    end

    def gitaly_ref_client
      @gitaly_ref_client ||= GitalyClient::RefService.new(self)
    end

    def gitaly_commit_client
      @gitaly_commit_client ||= GitalyClient::CommitService.new(self)
    end

    def gitaly_repository_client
      @gitaly_repository_client ||= GitalyClient::RepositoryService.new(self)
    end

    def gitaly_operation_client
      @gitaly_operation_client ||= GitalyClient::OperationService.new(self)
    end

    def gitaly_remote_client
      @gitaly_remote_client ||= GitalyClient::RemoteService.new(self)
    end

    def gitaly_blob_client
      @gitaly_blob_client ||= GitalyClient::BlobService.new(self)
    end

    def gitaly_conflicts_client(our_commit_oid, their_commit_oid, our_label: nil, their_label: nil)
      GitalyClient::ConflictsService.new(
        self, our_commit_oid, their_commit_oid, our_label:, their_label:)
    end

    def praefect_info_client
      @praefect_info_client ||= GitalyClient::PraefectInfoService.new(self)
    end

    def branch_names_contains_sha(sha)
      gitaly_ref_client.branch_names_contains_sha(sha)
    end

    def tag_names_contains_sha(sha)
      gitaly_ref_client.tag_names_contains_sha(sha)
    end

    def search_files_by_content(query, ref, options = {})
      return [] if empty? || query.blank?

      safe_query = Regexp.escape(query)
      ref ||= root_ref

      gitaly_repository_client.search_files_by_content(ref, safe_query, options)
    end

    def can_be_merged?(source_sha, target_sha)
      !gitaly_conflicts_client(source_sha, target_sha).conflicts?
    end

    def search_files_by_name(query, ref)
      safe_query = Regexp.escape(query.sub(%r{^/*}, ''))
      ref ||= root_ref

      return [] if empty? || safe_query.blank?

      gitaly_repository_client.search_files_by_name(ref, safe_query)
    end

    def search_files_by_regexp(filter, ref = 'HEAD')
      gitaly_repository_client.search_files_by_regexp(ref, filter)
    end

    def find_commits_by_message(query, ref, path, limit, offset)
      wrapped_gitaly_errors do
        gitaly_commit_client
          .commits_by_message(query, revision: ref, path:, limit:, offset:)
          .map { |c| commit(c) }
      end
    end

    def list_last_commits_for_tree(sha, path, offset: 0, limit: 25, literal_pathspec: true)
      wrapped_gitaly_errors do
        gitaly_commit_client.list_last_commits_for_tree(sha, path, offset:, limit:, literal_pathspec:)
      end
    end

    def list_commits_by_ref_name(refs)
      wrapped_gitaly_errors do
        gitaly_commit_client.list_commits_by_ref_name(refs)
      end
    end

    def last_commit_for_path(sha, path, literal_pathspec: true)
      wrapped_gitaly_errors do
        gitaly_commit_client.last_commit_for_path(sha, path, literal_pathspec:)
      end
    end

    def checksum
      # The exists? RPC is much cheaper, so we perform this request first
      raise NoRepository, 'Repository does not exists' unless exists?

      gitaly_repository_client.calculate_checksum
    rescue GRPC::NotFound
      raise NoRepository # Guard against data races.
    end

    def replicas
      wrapped_gitaly_errors do
        praefect_info_client.replicas
      end
    end

    def metadata
      wrapped_gitaly_errors do
        praefect_info_client.metadata
      end
    end

    def force_push?(oldrev, newrev)
      return false if empty?
      return false if Gitskiff::Git.blank_ref?(oldrev) || Gitskiff::Git.blank_ref?(newrev)

      !ancestor?(oldrev, newrev)
    end

    def diff_text(left_commit_sha, right_commit_sha)
      wrapped_gitaly_errors do
        gitaly_commit_client.raw_diff(left_commit_sha, right_commit_sha)
      end
    end

    def format_patch(left_commit_sha, right_commit_sha, encode_email_headers)
      wrapped_gitaly_errors do
        gitaly_commit_client.raw_patch(left_commit_sha, right_commit_sha, encode_email_headers)
      end
    end

    def close
    end

    def target
      type, id = gl_repository.split('-')
      @target ||= if type == 'repo'
                    Repo.find_by(id:)
                  elsif type == 'wiki_info'
                    WikiInfo.find_by(id:)
                  elsif type == 'code'
                    Code.find_by(id:)
                  end
    end

    private

    def empty_diff_stats
      GitObject::DiffStatsCollection.new([])
    end

    def uncached_has_local_branches?
      wrapped_gitaly_errors do
        gitaly_repository_client.has_local_branches?
      end
    end

    def gitaly_merged_branch_names(branch_names, root_sha)
      qualified_branch_names = branch_names.map { |b| "refs/heads/#{b}" }

      gitaly_ref_client.merged_branches(qualified_branch_names)
        .reject { |b| b.target == root_sha }
        .map(&:name)
    end

    def process_count_commits_options(options)
      options[:author] = Array(options[:author])
      if options[:from] || options[:to]
        ref =
          if options[:left_right] # Compare with merge-base for left-right
            "#{options[:from]}...#{options[:to]}"
          else
            "#{options[:from]}..#{options[:to]}"
          end

        options.merge(ref:)

      elsif options[:ref] && options[:left_right]
        from, to = options[:ref].match(/\A([^\.]*)\.{2,3}([^\.]*)\z/)[1..2]

        options.merge(from:, to:)
      else
        options
      end
    end

    def gitaly_submodule_url_for(ref, path)
      # We don't care about the contents so 1 byte is enough. Can't request 0 bytes, 0 means unlimited.
      commit_object = gitaly_commit_client.tree_entry(ref, path, 1)

      return unless commit_object && commit_object.type == :COMMIT

      urls = gitaly_submodule_urls_for(ref)
      urls && urls[path]
    end

    def gitaly_submodule_urls_for(ref)
      gitmodules = blob_at(ref, '.gitmodules')
      return unless gitmodules

      submodules = GitmodulesParser.new(gitmodules.data).parse
      submodules.each_with_object({}) do |(path, submodule), result|
        result[path] = submodule['url']
      end
    end

    # Returns true if the given ref name exists
    #
    # Ref names must start with `refs/`.
    def gitaly_ref_exists?(ref_name)
      gitaly_ref_client.ref_exists?(ref_name)
    end

    def gitaly_copy_gitattributes(revision)
      gitaly_repository_client.apply_gitattributes(revision)
    end

    def gitaly_delete_refs(*ref_names)
      gitaly_ref_client.delete_refs(refs: ref_names) if ref_names.any?
    end

    def trash_path
      File.join('trash', "#{magic_path(gl_repo_path)}_#{Time.now.to_i}")
    end
  end
end
