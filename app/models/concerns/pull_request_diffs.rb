# frozen_string_literal: true

module PullRequestDiffs
  extend ActiveSupport::Concern

  def body
    @body ||= pull_request_info.try(:body)
  end

  def body_from_lite_info
    @body_from_lite_info ||= lite_pull_request_info.try(:body)
  end

  def body_before_type_cast
    pull_request_info.try(:body_before_type_cast)
  end

  def body_changed?
    body != pull_request_info.try(:body)
  end

  def body_was
    pull_request_info.try(:body)
  end

  def body_change
    [ pull_request_info.try(:body), body ] if pull_request_info.try(:body) != body
  end

  def raw_compare
    if merged?
      Gitskiff::Git::Compare.new(
        target_repo.repository.raw_repository,
        diff_refs.base_sha,
        diff_refs.head_sha,
        straight: false)
    elsif saved?
      Gitskiff::Git::Compare.new(
        target_repo.repository.raw_repository,
        target_repo_branch,
        pull_head,
        straight: false)
    elsif can_be_created
      target_repo.repository.compare_source_branch(
        target_branch,
        source_repo.repository,
        source_branch,
        straight: false)
    end
  end

  def compare
    @compare ||= Compare.new(raw_compare, target_repo, straight: false)
  end

  def commits(pagination_params = {})
    @commits ||= {}
    @commits[pagination_params] ||= begin
      if saved? && st_commits.present? && st_commits.length < PullRequestInfo::PER_PAGE_COMMIT_COUNT
        limit = pagination_params[:limit].to_i
        commits = limit.positive? ? load_commits[0...limit] : load_commits
        Commit.decorate(commits, repo)
      else
        compare.commits(pagination_params)
      end
    end
  end

  def gitaly_commit_count
    @commit_count ||= compare.commit_count
  end

  def load_commits
    (pull_request_info&.st_commits || []).map do |commit_hash|
      Gitskiff::Git::Commit.new(repo.repository.raw_repository, commit_hash)
    end
  end

  def diff_refs
    @diff_refs ||= if pull_request_info.try(:diff_refs_valid?)
      pull_request_info.diff_refs
                   else
      repository_diff_refs
                   end
  end

  def diff_refs_from_lite_info
    @diff_refs_from_lite_info ||= if lite_pull_request_info.try(:diff_refs_valid?)
      lite_pull_request_info.diff_refs
                                  else
      repository_diff_refs
                                  end
  end

  def raw_diffs(options = {})
    raw = pull_request_info.st_diffs || []

    if pull_request_info.broken_diffs?
      Gitskiff::Git::DiffCollection.new([])
    elsif raw.respond_to?(:map)
      Gitskiff::Git::DiffCollection.new(raw, options)
    else
      Gitskiff::Git::DiffCollection.new([])
    end
  end

  def diffs(diff_options = {})
    return compare.diffs(diff_options) if new_record?

    head_sha = diff_options.delete(:head_sha)
    head_sha = diff_refs.head_sha if head_sha.nil?
    if head_sha.present? && commits.any? { |c| c.id.start_with?(head_sha) }
      base_sha = diff_options.delete(:base_sha) || diff_refs.base_sha
      Git::CompareService.new(repo, head_sha).call(repo, base_sha, base_sha:).diffs(diff_options)
    else
      Gitskiff::Diff::FileCollection::PullRequest.new(self, diff_options:)
    end
  end

  def valid_diffs?
    return true if new_record?
    diff_refs.complete? && !pull_request_info.broken_diffs?
  end

  def changed_file_paths
    cache_key = "pr_changed_files.#{repo_id}.#{diff_refs.base_sha}.#{diff_refs.head_sha}"
    Rails.cache.fetch(cache_key) do
      diff_deltas = repo.repository.raw_repository.diff_deltas(
        diff_refs.base_sha,
        diff_refs.head_sha
      )
      diff_deltas.map { |delta| delta.to_path.presence || delta.from_path }
    end
  end

  def to_diff
    return unless diff_refs.complete? && diff_refs.base_sha

    repo.repository.diff_text(diff_refs.base_sha, diff_refs.head_sha)
  end

  def to_patch(encode_email_headers = true)
    return unless diff_refs.complete? && diff_refs.base_sha

    repo.repository.format_patch(diff_refs.base_sha, diff_refs.head_sha, encode_email_headers)
  end

  def reload_code
    pull_request_info.save_git_content

    @diff_refs = nil
    @compare = nil
    @commits = nil

    check_mergeability(recheck: true)
  rescue => e
    info = {
      repo: target_repo.path_with_namespace,
      id:,
      iid:,
      message: e.message
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}, #{id}, #{info.to_json}"

    self.pull_request_info ||= PullRequestInfo.find_or_create_by(pull_request_id: id)
    raise e
  end

  def pr_notes
    Note.where("(noteable_type = 'PullRequest' AND noteable_id = :pr_id)", pr_id: id)
  end

  def comment_by_commit(current_user, commit_id, message)
    Note.create_comment_note_to_subject(self, current_user, commit_id, message)
  end

  private

  def pull_head_sha
    head_commit&.id
  end

  def source_branch_sha
    @source_branch_sha ||= if merged?
      merge_commit.merge_commit? ? merge_commit.parent_ids.last : merge_commit.id
                           else
      new_record? ? compare.head.id : pull_head_sha
                           end
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    nil
  end

  def branch_merge_base_sha
    @branch_merge_base_sha ||= if target_branch_sha && source_branch_sha
      target_repo.repository.merge_base(target_branch_sha, source_branch_sha)
                               end
  end

  def repository_diff_refs
    Gitskiff::Diff::DiffRefs.new(
      base_sha:  branch_merge_base_sha,
      start_sha: target_branch_sha,
      head_sha:  source_branch_sha
    )
  end
end
