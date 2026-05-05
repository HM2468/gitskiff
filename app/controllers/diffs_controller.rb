# frozen_string_literal: true

class DiffsController < RepoResourceController
  # GET /:owner/:repo_path/compare/*refs
  # refs format: from...to (merge-base diff) or from..to (direct diff)
  def compare
    @from, @to, @straight = parse_compare_refs(params[:refs])
    @compare    = CompareService.new(@repo, @from).execute(@repo, @to, straight: @straight)
    @diff_files = @compare.diffs(expanded: true).diff_files
    @diff_view  = parse_diff_view
    @commits    = @compare.commits
    emails = @commits.map(&:author_email).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  # GET /:owner/:repo_path/diffs/file_content
  # Unified expand-full-file endpoint for both commit diffs and compare diffs.
  # Params: path, view, and one of:
  #   - sha (commit diff)
  #   - from + to (compare diff)
  def file_content
    path = params[:path].presence
    return render json: { error: "missing params" }, status: :bad_request unless path

    diff_file, blob = resolve_diff_file(path)
    return unless diff_file && blob

    render json: DiffFileExpansionService.new(diff_file, blob).call
  end

  private

  def resolve_diff_file(path)
    if params[:sha].present?
      sha    = params[:sha]
      commit = @repo.repository.commit(sha)
      return render_not_found unless commit

      diffs     = commit.diffs(@repo, expanded: true, paths: [path])
      diff_file = diffs.diff_files.first
      blob_ref  = sha
    elsif params[:from].present? && params[:to].present?
      compare   = CompareService.new(@repo, params[:from]).execute(@repo, params[:to])
      diffs     = compare.diffs(paths: [path], expanded: true)
      diff_file = diffs.diff_files.find { |f| f.file_path == path }
      blob_ref  = params[:to]
    else
      render json: { error: "missing params" }, status: :bad_request
      return
    end

    unless diff_file
      render json: { error: "file not found in diff" }, status: :not_found
      return
    end

    if diff_file.binary?
      render json: { error: "binary file" }, status: :unprocessable_entity
      return
    end

    blob = @repo.repository.blob_at(blob_ref, path)
    unless blob
      render json: { error: "blob not found" }, status: :not_found
      return
    end

    [diff_file, blob]
  end

  def parse_compare_refs(refs_str)
    if refs_str.include?('...')
      parts = refs_str.split('...', 2)
      [parts[0], parts[1], false]
    elsif refs_str.include?('..')
      parts = refs_str.split('..', 2)
      [parts[0], parts[1], true]
    else
      [refs_str, @repo.default_branch, false]
    end
  end

  def parse_diff_view
    v = params[:view].presence&.to_sym || :unified
    %i[unified split].include?(v) ? v : :unified
  end

  def render_not_found
    render json: { error: "not found" }, status: :not_found
  end
end
