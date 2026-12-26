# frozen_string_literal: true

module Repos
  # Searches the file contents of one ref for a literal string, matching its
  # case unless params[:ignore_case] is set (git-grep through Gitaly, no
  # index). Availability comes first: the query length is bounded, Repos::CodeSearchLimiter bounds the searches
  # running at once, a search is abandoned after TIMEOUT seconds and Gitaly
  # stops after MAX_MATCHES matched lines or MAX_LINES lines (the same numbers
  # as in its search_files.go). Any failure refuses the search.
  #
  # Usage:
  #   result = Repos::CodeSearchService.new(repo, current_user, ref: 'main', q: 'todo', ignore_case: true).call
  #   result.payload[:files] # => [{ path:, blob_id:, hunks: [[{ number:, content:, match: }]] }]
  class CodeSearchService < Service::RepoBase
    MIN_QUERY_LENGTH = 3
    MAX_QUERY_LENGTH = 200
    TIMEOUT = 5
    MAX_MATCHES = 100
    MAX_LINES = 500

    def call
      query = params[:q].to_s
      return failure(:invalid_query, 422) unless query.valid_encoding?

      query = query.strip
      unless query.length.between?(MIN_QUERY_LENGTH, MAX_QUERY_LENGTH) && !query.match?(/[\r\n\0]/)
        return failure(:invalid_query, 422)
      end

      commit = !repo.empty_repo? && repository.commit(params[:ref].presence || repo.default_branch)
      return failure(:ref_not_found, 404) unless commit

      response = nil
      refused = CodeSearchLimiter.with_slot(current_user.id) { response = search(commit.id, query) }
      refused ? failure(refused, 429) : response
    rescue GRPC::DeadlineExceeded
      failure(:timeout, 422)
    rescue GRPC::ResourceExhausted, GRPC::Unavailable
      failure(:site_busy, 429)
    rescue StandardError => e
      Gitskiff::AppLogger.error("#{self.class.name}: repo #{repo.id}: #{e.class}: #{e.message}")
      failure(:failed, 422)
    end

    private

    def failure(reason, http_status)
      error(I18n.t("repos.code_search.errors.#{reason}", min: MIN_QUERY_LENGTH, max: MAX_QUERY_LENGTH),
            http_status:, error_type: reason)
    end

    def search(sha, query)
      chunks = repository.raw_repository.search_files_by_content(query, sha, timeout: TIMEOUT,
                                                                             case_sensitive: !ignore_case?)
      files, matches, lines = parse(chunks, sha, query)
      blob_ids = blob_ids_of(sha, files.keys)

      success(payload: {
        files: files.map { |path, hunks| { path:, blob_id: blob_ids[path], hunks: } },
        matches:,
        truncated: matches >= MAX_MATCHES || lines >= MAX_LINES
      })
    end

    def ignore_case?
      params[:ignore_case].present?
    end

    # Every chunk is one hunk of one file, its lines reading
    # "<sha>:<path>\0<number>\0<content>"
    def parse(chunks, sha, query)
      needle = ignore_case? ? query.downcase : query
      files = {}
      matches = 0
      lines = 0

      chunks.each do |chunk|
        hunk_path = nil
        hunk = []
        chunk.dup.force_encoding(Encoding::UTF_8).scrub.each_line(chomp: true) do |line|
          prefixed_path, number, content = line.split("\0", 3)
          next unless content

          hunk_path = prefixed_path.delete_prefix("#{sha}:")
          match = (ignore_case? ? content.downcase : content).include?(needle)
          matches += 1 if match
          lines += 1
          hunk << { number: number.to_i, content:, match: }
        end
        (files[hunk_path] ||= []) << hunk if hunk_path
      end

      [ files, matches, lines ]
    end

    # One Gitaly call for all the matched files, without their contents
    def blob_ids_of(sha, paths)
      return {} if paths.empty?

      GitObject::Blob.batch(repository.raw_repository, paths.map { |path| [ sha, path ] }, blob_size_limit: 0)
                     .compact.to_h { |blob| [ blob.path.dup.force_encoding(Encoding::UTF_8).scrub, blob.id ] }
    end
  end
end
