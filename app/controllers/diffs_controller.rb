# frozen_string_literal: true

class DiffsController < RepoResourceController
  # GET /:namespace/:repo_path/compare/*refs
  # Convention everywhere in this controller: from = base ref, to = head ref
  # (GitHub-style base...head), the same order CompareService#call takes.
  def compare
    @from, @to, @straight = parse_compare_refs(params[:refs])
    @compare    = Git::CompareService.new(@repo).call(@from, @to, straight: @straight)
    @diff_view  = parse_diff_view

    all_commits  = @compare.commits
    @total_commits = all_commits.size
    @commits     = all_commits.first(PAGE_SIZE_LG)
    @more_commits = @total_commits > PAGE_SIZE_LG
    emails = @commits.map(&:author_email).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)

    all_diff_files  = @compare.diffs(expanded: true).diff_files
    @total_diff_files = all_diff_files.size
    @diff_files     = all_diff_files.first(PAGE_SIZE_SM)
    @more_diffs     = @total_diff_files > PAGE_SIZE_SM

    # File tree always loads all files for the sidebar
    @all_diff_files = all_diff_files

    # Nothing to show between the two refs: the landing offers the refs that
    # do hold commits the base lacks instead
    if @compare.same? || @diff_files.empty?
      @suggestions = Repos::CompareSuggestionsService.new(@repo, current_user, base: @from).call.payload[:suggestions]
    end
  end

  # GET /:namespace/:repo_path/diffs/compare_commits?from=&to=&page=&per_page=
  # The compare page's sidebar scrolls by PAGE_SIZE_LG; the PR Commits tab
  # asks for its own, smaller page so its "Load more" shows sooner. A caller
  # must pass the same per_page its first page was rendered with.
  def compare_commits
    from, to, straight = parse_compare_refs_from_params
    compare  = Git::CompareService.new(@repo).call(from, to, straight:)
    page     = page_param
    per_page = clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    all      = compare.commits
    commits  = all.drop((page - 1) * per_page).first(per_page)
    has_more = all.size > page * per_page

    emails = commits.map(&:author_email).uniq
    commit_users = User.where(email: emails).index_by(&:email)

    render json: {
      html:     render_to_string(partial: 'diffs/compare_commits_page', formats: [ :html ],
                                 locals: { commits:, commit_users_by_email: commit_users,
                                           owner: params[:namespace], repo_path: params[:repo_path] }),
      has_more:,
      next_page: page + 1
    }
  end

  # GET /:namespace/:repo_path/diffs/compare_diffs?from=&to=&page=
  # Optional: path= to fetch a single file diff
  def compare_diffs
    from, to, straight = parse_compare_refs_from_params
    diff_view = parse_diff_view
    compare   = Git::CompareService.new(@repo).call(from, to, straight:)

    review = params[:review] == '1'

    if (path = params[:path].presence)
      file = compare.diffs(expanded: true).diff_files.find { |f| f.file_path == path }
      return render json: { error: 'not found' }, status: :not_found unless file

      return render json: {
        html: render_to_string(partial: 'diffs/compare_diff_files', formats: [ :html ],
                               locals: { diff_files: [ file ], from:, to:,
                                         diff_view:, review:,
                                         owner: params[:namespace], repo_path: params[:repo_path] })
      }
    end

    page      = page_param
    all_files = compare.diffs(expanded: true).diff_files
    files     = all_files.drop((page - 1) * PAGE_SIZE_SM).first(PAGE_SIZE_SM)
    has_more  = all_files.size > page * PAGE_SIZE_SM

    render json: {
      html:     render_to_string(partial: 'diffs/compare_diff_files', formats: [ :html ],
                                 locals: { diff_files: files, from:, to:,
                                           diff_view:, review:,
                                           owner: params[:namespace], repo_path: params[:repo_path] }),
      has_more:,
      next_page: page + 1
    }
  end

  # page is the one-based index of the next file. A byte-limited response
  # can consume fewer files than the usual batch.
  def pull_preview
    base, head = params[:from], params[:to]
    return head(:bad_request) unless [base, head].all? { |sha| sha.to_s.match?(/\A[0-9a-f]{40}\z/) }

    @diff_view = parse_diff_view
    preview = Repos::PullRequests::DiffPreview.new(@repo, base, head)
    entries = preview.entries
    index = page_param - 1
    path = params[:path].presence
    batch = if path
              entry = entries.find { |item| item.file_path == path }
              return head(:not_found) unless entry
              [entry]
            else
              entries.slice(index, PAGE_SIZE_SM) || []
            end
    patches = preview.patches(batch)
    if path && params[:expand] == '1'
      return render_expanded_preview(patches[path], path)
    end
    payload = { html: "", has_more: false, next_page: index + 1 }
    consumed = 0
    batch.each do |entry|
      file = patches[entry.file_path]
      # An aggregate Gitaly limit can cut a batch short. Start the next
      # request at this entry, giving it the full budget on its own.
      break if !file && consumed.positive?
      file ||= preview.patches([entry])[entry.file_path] if batch.size > 1
      fragment = if file
                   render_to_string(partial: 'diffs/compare_diff_files', formats: [:html],
                                    locals: { diff_files: [file], from: base, to: head, diff_view: @diff_view,
                                              owner: params[:namespace], repo_path: params[:repo_path], review: logged_in?, paged_preview: true })
                 end
      next_page = index + consumed + 2
      candidate = { html: payload[:html] + fragment.to_s, has_more: !path && next_page <= entries.size, next_page: }
      if fragment.nil? || candidate.to_json.bytesize > Repos::PullRequests::DiffPreview::RESPONSE_BYTES
        break if consumed.positive?

        candidate[:html] = render_to_string(partial: 'shared/warning_banner', formats: [:html],
                                            locals: { message: t('repos.pull_requests.show.diff_file_limited', path: entry.file_path) })
      end
      payload = candidate
      consumed += 1
    end
    render json: payload
  end

  # GET /:namespace/:repo_path/diffs/file_content
  # Unified expand-full-file endpoint for both commit diffs and compare diffs.
  # Params: path, view, and one of:
  #   - sha (commit diff)
  #   - from + to (compare diff)
  def file_content
    path = params[:path].presence
    return render json: { error: 'missing params' }, status: :bad_request unless path

    diff_file, blob = resolve_diff_file(path)
    return unless diff_file && blob

    render json: Git::DiffExpansionService.new(diff_file, blob).call
  end

  private

  def render_expanded_preview(file, path)
    limited = { error: t('repos.pull_requests.show.diff_file_limited', path:) }
    return render(json: limited, status: 413) if !file || file.too_large?
    return head(:unprocessable_entity) if file.binary? || file.deleted_file?

    blob = file.new_blob
    return head(:not_found) unless blob
    return render(json: limited, status: 413) if blob.size > GitObject::Diff.patch_hard_limit_bytes

    json = Git::DiffExpansionService.new(file, blob).call.to_json
    return render(json: limited, status: 413) if json.bytesize > Repos::PullRequests::DiffPreview::RESPONSE_BYTES

    render json: json
  end

  def resolve_diff_file(path)
    if params[:sha].present?
      sha    = params[:sha]
      commit = @repo.repository.commit(sha)
      return render_not_found unless commit

      diffs     = commit.diffs(@repo, expanded: true, paths: [ path ])
      diff_file = diffs.diff_files.first
      blob_ref  = sha
    elsif params[:from].present? && params[:to].present?
      compare   = Git::CompareService.new(@repo).call(params[:from], params[:to])
      diffs     = compare.diffs(paths: [ path ], expanded: true)
      diff_file = diffs.diff_files.find { |f| f.file_path == path }
      blob_ref  = params[:to]
    else
      render json: { error: 'missing params' }, status: :bad_request
      return
    end

    unless diff_file
      render json: { error: 'file not found in diff' }, status: :not_found
      return
    end

    if diff_file.binary?
      render json: { error: 'binary file' }, status: :unprocessable_entity
      return
    end

    blob = @repo.repository.blob_at(blob_ref, path)
    unless blob
      render json: { error: 'blob not found' }, status: :not_found
      return
    end

    [ diff_file, blob ]
  end

  def parse_compare_refs_from_params
    from = params[:from].presence || @repo.default_branch
    to   = params[:to].presence   || @repo.default_branch
    straight = params[:straight] == 'true'
    [ from, to, straight ]
  end

  def parse_compare_refs(refs_str)
    if refs_str.include?('...')
      parts = refs_str.split('...', 2)
      [ parts[0], parts[1], false ]
    elsif refs_str.include?('..')
      parts = refs_str.split('..', 2)
      [ parts[0], parts[1], true ]
    else
      [ refs_str, @repo.default_branch, false ]
    end
  end

  def parse_diff_view
    v = params[:view].presence&.to_sym || :unified
    %i[unified split].include?(v) ? v : :unified
  end

  def render_not_found
    render json: { error: 'not found' }, status: :not_found
  end
end
