# frozen_string_literal: true

module Gitaly
  module Client
    class CommitService
      include Gitskiff::EncodingHelper

      def initialize(repository)
        @gitaly_repo = repository.gitaly_repository
        @repository = repository
      end

      def ls_files(revision)
        request = Gitaly::ListFilesRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision)
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_files, request, timeout: Gitaly::Client.medium_timeout)
        response.flat_map do |msg|
          msg.paths.map { |d| Gitskiff::EncodingHelper.encode!(d.dup) }
        end
      end

      def ancestor?(ancestor_id, child_id)
        request = Gitaly::CommitIsAncestorRequest.new(
          repository: @gitaly_repo,
          ancestor_id:,
          child_id:
        )

        Gitaly::Client.call(@repository.storage, :commit_service, :commit_is_ancestor, request, timeout: Gitaly::Client.fast_timeout).value
      end

      def diff(from, to, options = {})
        from_id = case from
                  when NilClass
                    GitObject::EMPTY_TREE_ID
                  else
                    if from.respond_to?(:oid)
                      from.oid
                    else
                      from
                    end
                  end

        to_id = case to
                when NilClass
                  GitObject::EMPTY_TREE_ID
                else
                  if to.respond_to?(:oid)
                    to.oid
                  else
                    to
                  end
                end

        request_params = diff_between_commits_request_params(from_id, to_id, options)

        call_commit_diff(request_params, options)
      end

      def diff_deltas(from, to, options = {})
        from_id = from || GitObject::EMPTY_TREE_ID
        to_id = to || GitObject::EMPTY_TREE_ID

        request_params = diff_between_commits_request_params(from_id, to_id, options)

        request = Gitaly::CommitDeltaRequest.new(request_params)
        response = Gitaly::Client.call(@repository.storage, :diff_service, :commit_delta, request, timeout: Gitaly::Client.fast_timeout)
        response.flat_map { |msg| msg.deltas }
      end

      def diff_from_parent(commit, options = {})
        request_params = diff_from_parent_request_params(commit, options)

        call_commit_diff(request_params, options)
      end

      def commit_deltas(commit)
        request = Gitaly::CommitDeltaRequest.new(diff_from_parent_request_params(commit))
        response = Gitaly::Client.call(@repository.storage, :diff_service, :commit_delta, request, timeout: Gitaly::Client.fast_timeout)
        response.flat_map { |msg| msg.deltas }
      end

      def tree_entry(ref, path, limit = nil)
        if Pathname.new(path).cleanpath.to_s.start_with?('../')
          # The TreeEntry RPC should return an empty response in this case but in
          # Gitaly 0.107.0 and earlier we get an exception instead. This early return
          # saves us a Gitaly roundtrip while also avoiding the exception.
          return
        end

        request = Gitaly::TreeEntryRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(ref),
          path: encode_binary(path),
          limit: limit.to_i
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :tree_entry, request, timeout: Gitaly::Client.medium_timeout)

        entry = nil
        data = []
        response.each do |msg|
          if entry.nil?
            entry = msg

            break unless entry.type == :BLOB
          end

          data << msg.data
        end
        entry.data = data.join

        entry unless entry.oid.blank?
      rescue GRPC::NotFound
        nil
      end

      def tree_entries(repository, revision, path, recursive, pagination_params)
        request = Gitaly::GetTreeEntriesRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision),
          path: path.present? ? encode_binary(path) : '.',
          recursive:,
          pagination_params:
        )
        request.sort = Gitaly::GetTreeEntriesRequest::SortBy::TREES_FIRST if pagination_params

        response = Gitaly::Client.call(@repository.storage, :commit_service, :get_tree_entries, request, timeout: Gitaly::Client.medium_timeout)

        cursor = nil

        entries = response.flat_map do |message|
          cursor = message.pagination_cursor if message.pagination_cursor
          message.entries.map do |gitaly_tree_entry|
            GitObject::TreeEntry.new(
              id: gitaly_tree_entry.oid,
              root_id: gitaly_tree_entry.root_oid,
              type: gitaly_tree_entry.type.downcase,
              mode: gitaly_tree_entry.mode.to_s(8),
              name: File.basename(gitaly_tree_entry.path),
              path: encode_binary(gitaly_tree_entry.path),
              flat_path: encode_binary(gitaly_tree_entry.flat_path),
              commit_id: gitaly_tree_entry.commit_oid,
              tree_id: gitaly_tree_entry.tree_oid
            )
          end
        end

        [ entries, cursor ]
      end

      def ls_tree(ref, long: true, recursive: true, trees: true, max_count: 0)
        request = Gitaly::ListSimpleTreeRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(ref),
          long:,
          recursive:,
          trees:,
          max_count:
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_simple_tree, request, timeout: Gitaly::Client.medium_timeout)

        response.flat_map do |message|
          message.entries.map do |gitaly_tree_entry|
            GitObject::TreeEntry.new(
              id: gitaly_tree_entry.oid,
              type: gitaly_tree_entry.type.downcase,
              mode: gitaly_tree_entry.mode.to_s(8),
              name: File.basename(gitaly_tree_entry.path),
              path: encode_binary(gitaly_tree_entry.path),
              size: gitaly_tree_entry.size
            )
          end
        end
      end

      def commit_count(ref, options = {})
        request = Gitaly::CountCommitsRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(ref),
          all: !!options[:all],
          first_parent: !!options[:first_parent],
          global_options: parse_global_options!(options),
          query: options[:query],
        )
        request.after = Google::Protobuf::Timestamp.new(seconds: options[:after].to_i) if options[:after].present?
        request.before = Google::Protobuf::Timestamp.new(seconds: options[:before].to_i) if options[:before].present?
        request.path = encode_binary(options[:path]) if options[:path].present?
        request.max_count = options[:max_count] if options[:max_count].present?
        request.authors = encode_repeated(options[:author]) if options[:author].present?

        Gitaly::Client.call(@repository.storage, :commit_service, :count_commits, request, timeout: Gitaly::Client.medium_timeout).count
      end

      def diverging_commit_count(from, to, max_count:)
        request = Gitaly::CountDivergingCommitsRequest.new(
          repository: @gitaly_repo,
          from: encode_binary(from),
          to: encode_binary(to),
          max_count:
        )
        response = Gitaly::Client.call(@repository.storage, :commit_service, :count_diverging_commits, request, timeout: Gitaly::Client.medium_timeout)
        [ response.left_count, response.right_count ]
      end

      def list_last_commits_for_tree(revision, path, offset: 0, limit: 25, literal_pathspec: false)
        request = Gitaly::ListLastCommitsForTreeRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision),
          path: encode_binary(path.to_s),
          offset:,
          limit:,
          global_options: parse_global_options!(literal_pathspec:)
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_last_commits_for_tree, request, timeout: Gitaly::Client.medium_timeout)

        response.each_with_object({}) do |gitaly_response, hsh|
          gitaly_response.commits.each do |commit_for_tree|
            hsh[commit_for_tree.path_bytes] = GitObject::Commit.new(@repository, commit_for_tree.commit)
          end
        end
      end

      def last_commit_for_path(revision, path, literal_pathspec: false)
        request = Gitaly::LastCommitForPathRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision),
          path: encode_binary(path.to_s),
          global_options: parse_global_options!(literal_pathspec:)
        )

        gitaly_commit = Gitaly::Client.call(@repository.storage, :commit_service, :last_commit_for_path, request, timeout: Gitaly::Client.medium_timeout).commit
        return unless gitaly_commit

        GitObject::Commit.new(@repository, gitaly_commit)
      end

      def raw_diff(left_commit_sha, right_commit_sha)
        request = Gitaly::RawDiffRequest.new(
          repository: @gitaly_repo,
          left_commit_id: left_commit_sha,
          right_commit_id: right_commit_sha
        )
        response = Gitaly::Client.call(@repository.storage, :diff_service, :raw_diff, request, timeout: Gitaly::Client.medium_timeout)
        response.map(&:data).join
      end

      def raw_patch(left_commit_sha, right_commit_sha, encode_email_headers)
        request = Gitaly::RawPatchRequest.new(
          repository: @gitaly_repo,
          left_commit_id: left_commit_sha,
          right_commit_id: right_commit_sha,
          encode_email_headers:
        )
        response = Gitaly::Client.call(@repository.storage, :diff_service, :raw_patch, request, timeout: Gitaly::Client.medium_timeout)
        response.map(&:data).join
      end

      def diff_stats(left_commit_sha, right_commit_sha)
        request = Gitaly::DiffStatsRequest.new(
          repository: @gitaly_repo,
          left_commit_id: left_commit_sha,
          right_commit_id: right_commit_sha
        )

        response = Gitaly::Client.call(@repository.storage, :diff_service, :diff_stats, request, timeout: Gitaly::Client.medium_timeout)
        response.flat_map { |rsp| rsp.stats.to_a }
      end

      def find_changed_paths(commits)
        request = Gitaly::FindChangedPathsRequest.new(
          repository: @gitaly_repo,
          commits:
        )

        response = Gitaly::Client.call(@repository.storage, :diff_service, :find_changed_paths, request, timeout: Gitaly::Client.medium_timeout)
        response.flat_map do |msg|
          msg.paths.map do |path|
            GitObject::ChangedPath.new(
              status: path.status,
              path:  Gitskiff::EncodingHelper.encode!(path.path)
            )
          end
        end
      end

      def list_commits(revisions, reverse: false, pagination_params: nil, timeout: Gitaly::Client.medium_timeout)
        request = Gitaly::ListCommitsRequest.new(
          repository: @gitaly_repo,
          revisions: Array.wrap(revisions),
          reverse:,
          pagination_params:
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_commits, request, timeout:)
        consume_commits_response(response)
      end

      # List all commits which are new in the repository. If commits have been pushed into the repo
      def list_new_commits(revisions, allow_quarantine: false, timeout: Gitaly::Client.medium_timeout)
        git_env = GitObject::HookEnv.all(@gitaly_repo.gl_repository)
        if allow_quarantine && git_env['GIT_OBJECT_DIRECTORY_RELATIVE'].present?
          # If we have a quarantine environment, then we can optimize the check
          # by doing a ListAllCommitsRequest. Instead of walking through
          # references, we just walk through all quarantined objects, which is
          # a lot more efficient. To do so, we throw away any alternate object
          # directories, which point to the main object directory of the
          # repository, and only keep the object directory which points into
          # the quarantine object directory.
          quarantined_repo = @gitaly_repo.dup
          quarantined_repo.git_alternate_object_directories = Google::Protobuf::RepeatedField.new(:string)

          request = Gitaly::ListAllCommitsRequest.new(
            repository: quarantined_repo
          )

          response = Gitaly::Client.call(@repository.storage, :commit_service, :list_all_commits, request, timeout:)
          consume_commits_response(response)
        else
          list_commits(Array.wrap(revisions) + %w[--not --all], timeout:)
        end
      end

      # Check against the main object database, never the incoming quarantine.
      # Missing replies are errors: treating them as absent objects hides RPC failures.
      def object_existence_map(oids, timeout: Gitaly::Client.medium_timeout)
        return {} if oids.empty?

        repository = @gitaly_repo.dup
        repository.git_object_directory = ''
        repository.git_alternate_object_directories = Google::Protobuf::RepeatedField.new(:string)
        # The first message initializes the repository; Gitaly consumes revisions
        # only from subsequent messages in this bidirectional stream.
        requests = [ Gitaly::CheckObjectsExistRequest.new(repository:),
                    Gitaly::CheckObjectsExistRequest.new(revisions: oids) ]
        response = Gitaly::Client.call(@repository.storage, :commit_service, :check_objects_exist, requests.each, timeout:)
        result = response.each_with_object({}) do |message, map|
          message.revisions.each { |revision| map[revision.name] = revision.exists }
        end
        raise IOError, 'Incomplete object existence response' unless oids.all? { |oid| result.key?(oid) }

        result
      end

      def list_commits_by_oid(oids)
        return [] if oids.empty?

        request = Gitaly::ListCommitsByOidRequest.new(repository: @gitaly_repo, oid: oids)

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_commits_by_oid, request, timeout: Gitaly::Client.medium_timeout)
        consume_commits_response(response)
      rescue GRPC::NotFound # If no repository is found, happens mainly during testing
        []
      end

      def commits_by_message(query, revision: '', path: '', limit: 1000, offset: 0, literal_pathspec: true)
        request = Gitaly::CommitsByMessageRequest.new(
          repository: @gitaly_repo,
          query:,
          revision: encode_binary(revision),
          path: encode_binary(path),
          limit: limit.to_i,
          offset: offset.to_i,
          global_options: parse_global_options!(literal_pathspec:)
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :commits_by_message, request, timeout: Gitaly::Client.medium_timeout)
        consume_commits_response(response)
      end

      def languages(ref = nil)
        request = Gitaly::CommitLanguagesRequest.new(repository: @gitaly_repo, revision: ref || '')
        response = Gitaly::Client.call(@repository.storage, :commit_service, :commit_languages, request, timeout: Gitaly::Client.long_timeout)

        response.languages.map { |l| { language: l.name, color: l.color, percent: l.share.round(1) } }
      end

      def lines(ref = nil, limit = 1.megabyte)
        request = Gitaly::CommitLinesRequest.new(repository: @gitaly_repo, revision: ref || '', limit:)
        response = Gitaly::Client.call(@repository.storage, :commit_service, :commit_lines, request, timeout: Gitaly::Client.long_timeout)

        response.lines
      end

      def raw_blame(revision, path, range:)
        request = Gitaly::RawBlameRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision),
          path: encode_binary(path),
          range: (encode_binary(range) if range)
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :raw_blame, request, timeout: Gitaly::Client.medium_timeout)
        response.reduce([]) { |memo, msg| memo << msg.data }.join
      end

      def find_commit(revision)
        return call_find_commit(revision) unless Gitskiff::SafeRequestStore.active?

        # We don't use Gitskiff::SafeRequestStore.fetch(key) { ... } directly
        # because "revision" can be a branch name, so we can't use it as a key
        # as it could point to another commit later on (happens a lot in
        # tests).
        key = {
          storage: @gitaly_repo.storage_name,
          relative_path: @gitaly_repo.relative_path,
          commit_id: revision
        }
        return Gitskiff::SafeRequestStore[key] if Gitskiff::SafeRequestStore.exist?(key)

        commit = call_find_commit(revision)

        if Gitaly::Client.ref_name_caching_allowed?
          Gitskiff::SafeRequestStore[key] = commit
          return commit
        end

        return unless commit

        key[:commit_id] = commit.id
        Gitskiff::SafeRequestStore[key] = commit
      end

      def commit_stats(revision)
        request = Gitaly::CommitStatsRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision)
        )
        response = Gitaly::Client.call(@repository.storage, :commit_service, :commit_stats, request, timeout: Gitaly::Client.medium_timeout)

        GitObject::CommitStats.new(
          id: response.stats.oid,
          additions: response.stats.additions,
          deletions: response.stats.deletions,
        )
      end

      def commits_stats(commit_ids)
        request = Gitaly::CommitsStatsRequest.new(repository: @gitaly_repo)

        enum = Enumerator.new do |y|
          commit_ids.each_slice(20) do |ids|
            request.commit_ids = encode_repeated(ids)

            y.yield request

            request = Gitaly::CommitsStatsRequest.new
          end
        end

        response = Gitaly::Client.call(@repository.storage, :commit_service, :commits_stats, enum, timeout: Gitaly::Client.long_timeout)

        response.each_with_object({}) do |message, result|
          message.stats.each do |stat|
            result[stat.oid] = GitObject::CommitStats.new(
              id: stat.oid,
              additions: stat.additions,
              deletions: stat.deletions,
            )
          end
        end
      end

      def find_commits(options)
        request = Gitaly::FindCommitsRequest.new(
          repository:   @gitaly_repo,
          limit:        options[:limit],
          offset:       options[:offset],
          follow:       options[:follow],
          skip_merges:  options[:skip_merges],
          all:          !!options[:all],
          first_parent: !!options[:first_parent],
          global_options: parse_global_options!(options),
          disable_walk: true, # This option is deprecated. The 'walk' implementation is being removed.
          trailers: options[:trailers],
          query: options[:query]
        )
        request.after    = Gitaly::Client.timestamp(options[:after]) if options[:after]
        request.before   = Gitaly::Client.timestamp(options[:before]) if options[:before]
        request.revision = encode_binary(options[:ref]) if options[:ref]
        request.authors   = encode_repeated(options[:author]) if options[:author].present?
        request.order    = options[:order].upcase.sub('DEFAULT', 'NONE') if options[:order].present?

        request.paths = encode_repeated(Array(options[:path])) if options[:path].present?

        response = Gitaly::Client.call(@repository.storage, :commit_service, :find_commits, request, timeout: Gitaly::Client.medium_timeout)
        consume_commits_response(response)
      end

      def filter_shas_with_signatures(shas)
        request = Gitaly::FilterShasWithSignaturesRequest.new(repository: @gitaly_repo)

        enum = Enumerator.new do |y|
          shas.each_slice(20) do |revs|
            request.shas = encode_repeated(revs)

            y.yield request

            request = Gitaly::FilterShasWithSignaturesRequest.new
          end
        end

        response = Gitaly::Client.call(@repository.storage, :commit_service, :filter_shas_with_signatures, enum, timeout: Gitaly::Client.fast_timeout)
        response.flat_map do |msg|
          msg.shas.map { |sha| Gitskiff::EncodingHelper.encode!(sha) }
        end
      end

      def get_commit_signatures(commit_ids)
        request = Gitaly::GetCommitSignaturesRequest.new(repository: @gitaly_repo, commit_ids:)
        response = Gitaly::Client.call(@repository.storage, :commit_service, :get_commit_signatures, request, timeout: Gitaly::Client.fast_timeout)

        signatures = Hash.new { |h, k| h[k] = [ +''.b, +''.b ] }
        current_commit_id = nil

        response.each do |message|
          current_commit_id = message.commit_id if message.commit_id.present?

          signatures[current_commit_id].first << message.signature
          signatures[current_commit_id].last << message.signed_text
        end

        signatures
      rescue GRPC::InvalidArgument => ex
        raise ArgumentError, ex
      end

      def get_commit_messages(commit_ids, timeout: Gitaly::Client.fast_timeout)
        request = Gitaly::GetCommitMessagesRequest.new(repository: @gitaly_repo, commit_ids:)
        response = Gitaly::Client.call(@repository.storage, :commit_service, :get_commit_messages, request, timeout:)

        messages = Hash.new { |h, k| h[k] = +''.b }
        current_commit_id = nil

        response.each do |rpc_message|
          current_commit_id = rpc_message.commit_id if rpc_message.commit_id.present?

          messages[current_commit_id] << rpc_message.message
        end

        messages
      end

      def get_info_by_short_log(revision, group)
        case group
        when :committer
          group_type = Gitaly::GetInfoByShortLogRequest::GroupType::COMMITTER
        when :author
          group_type = Gitaly::GetInfoByShortLogRequest::GroupType::AUTHOR
        else
          raise ArgumentError.new("invalid group: #{group}")
        end

        request = Gitaly::GetInfoByShortLogRequest.new(repository: @gitaly_repo, revision: encode_binary(revision), group: group_type)
        response = Gitaly::Client.call(@repository.storage, :commit_service, :get_info_by_short_log, request, timeout: Gitaly::Client.default_timeout)
        result = {}
        response.each do |message|
          message.data.each do |k, v|
            email = encode_utf8(k)
            result[email] = OpenStruct.new(email:, name: encode_utf8(v.name), count: v.count)
          end
        end
        result
      end

      def list_commits_by_ref_name(refs)
        request = Gitaly::ListCommitsByRefNameRequest
          .new(repository: @gitaly_repo, ref_names: refs.map { |ref| encode_binary(ref) })

        response = Gitaly::Client.call(@repository.storage, :commit_service, :list_commits_by_ref_name, request, timeout: Gitaly::Client.medium_timeout)

        commit_refs = response.flat_map do |message|
          message.commit_refs.map do |commit_ref|
            [ encode_utf8(commit_ref.ref_name), GitObject::Commit.new(@repository, commit_ref.commit) ]
          end
        end

        Hash[commit_refs]
      end

      private

      def parse_global_options!(options)
        literal_pathspec = options.delete(:literal_pathspec)
        Gitaly::GlobalOptions.new(literal_pathspecs: literal_pathspec)
      end

      def call_commit_diff(request_params, options = {})
        request_params[:ignore_whitespace_change] = options.fetch(:ignore_whitespace_change, false)
        request_params[:enforce_limits] = options.fetch(:limits, true)
        request_params[:collapse_diffs] = !options.fetch(:expanded, true)
        request_params.merge!(GitObject::DiffCollection.limits(options).to_h)

        request = Gitaly::CommitDiffRequest.new(request_params)
        response = Gitaly::Client.call(@repository.storage, :diff_service, :commit_diff, request, timeout: Gitaly::Client.medium_timeout)
        Gitaly::Client::DiffStitcher.new(response)
      end

      def diff_from_parent_request_params(commit, options = {})
        parent_id = commit.parent_ids.first || GitObject::EMPTY_TREE_ID

        diff_between_commits_request_params(parent_id, commit.id, options)
      end

      def diff_between_commits_request_params(from_id, to_id, options)
        {
          repository: @gitaly_repo,
          left_commit_id: from_id,
          right_commit_id: to_id,
          paths: options.fetch(:paths, []).compact.map { |path| encode_binary(path) }
        }
      end

      def consume_commits_response(response)
        response.flat_map do |message|
          message.commits.map do |gitaly_commit|
            GitObject::Commit.new(@repository, gitaly_commit)
          end
        end
      end

      def encode_repeated(array)
        Google::Protobuf::RepeatedField.new(:bytes, array.map { |s| encode_binary(s) })
      end

      def call_find_commit(revision)
        request = Gitaly::FindCommitRequest.new(
          repository: @gitaly_repo,
          revision: encode_binary(revision)
        )

        response = Gitaly::Client.call(@repository.storage, :commit_service, :find_commit, request, timeout: Gitaly::Client.medium_timeout)

        response.commit
      end
    end
  end
end
