# frozen_string_literal: true

module Repos
  class LogsTreeService < Service::RepoBase
    include ExtractsPath

    LIMIT = 25
    MAX_ENTRIES   = 200
    MAX_COMMITS   = 50_000

    def initialize(repo, current_user, ref_and_path:, offset: 0)
      super(repo, current_user)
      @ref, @path = extract_ref_and_path(ref_and_path)
      @offset     = [ offset.to_i, 0 ].max
    end

    def call
      return error('Branch or tag does not exist', http_status: 404) if repo.empty_repo?

      commit = repository.commit(@ref)
      return error('Branch or tag does not exist', http_status: 404) unless commit

      tree              = repository.tree(commit.id, @path)
      tree_entries_count = tree.tree? ? tree.entries.count : 0

      if hide?(tree_entries_count, commit)
        return success(payload: { path: @path, commit_count: 0, has_more: false,
                                   limit: LIMIT, logs_tree: {} })
      end

      ensured_path = @path.empty? ? '' : File.join(@path, '')
      tree_hash    = tree.entries.each_with_object({}) { |e, h| h[e.path] = e }
      contents     = repository.list_last_commits_for_tree(commit.id, ensured_path,
                                                           offset: @offset, limit: LIMIT)
      lfs_map      = repository.list_lfs_for_tree(commit.id, tree,
                                                   offset: @offset, limit: LIMIT)

      logs = contents.each_with_object({}) do |(file_path, file_commit), result|
        entry = tree_hash[file_path]
        next unless entry

        lfs_info = lfs_map[file_path] || {}
        result[entry.flat_path] = {
          commit:     CommitSerializer.hash_for(file_commit),
          lfs:        !!lfs_info[:lfs],
          human_size: lfs_info[:human_size]
        }
      end

      success(payload: {
        path:         @path,
        commit_count: repository.commit_count_by_id(commit.id, { path: @path }),
        has_more:     tree_entries_count > (@offset + LIMIT),
        limit:        LIMIT,
        logs_tree:    logs
      })
    end

    private

    # Blank for an empty repo (no default branch); call answers 404 then
    def extract_ref_and_path(raw)
      return [ '', '' ] if raw.blank?

      @repo = repo
      ref, path = extract_ref(raw)
      ref.strip!
      [ ref, path ]
    end

    def hide?(tree_entries_count, commit)
      return true if tree_entries_count.zero? || tree_entries_count > MAX_ENTRIES

      repository.commit_count(commit.id) > MAX_COMMITS
    end
  end
end
