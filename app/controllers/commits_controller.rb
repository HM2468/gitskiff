# frozen_string_literal: true

class CommitsController < RepoResourceController
  before_action :set_ref, only: [ :index ]

  # GET /:owner/:repo_path/commit/:sha
  def show
    @commit = @repo.repository.commit(params[:sha])
    return render_404 unless @commit

    @diffs      = @commit.diffs(@repo, expanded: true)
    @diff_files = @diffs.diff_files
    @diff_view  = params[:view].presence&.to_sym || :unified
    @diff_view  = :unified unless %i[unified split].include?(@diff_view)
    @commit_branches = @repo.repository.branch_names_contains_sha(@commit.sha)
  end

  # GET /:owner/:repo_path/commit_file?sha=&path=
  # Returns full file content as diff rows, preserving add/del highlighting.
  def file_content
    sha  = params[:sha].presence
    path = params[:path].presence
    return render json: { error: "missing params" }, status: :bad_request unless sha && path

    commit = @repo.repository.commit(sha)
    return render json: { error: "commit not found" }, status: :not_found unless commit

    diffs = commit.diffs(@repo, expanded: true, paths: [path])
    diff_file = diffs.diff_files.first
    return render json: { error: "file not found in diff" }, status: :not_found unless diff_file
    return render json: { error: "binary file" }, status: :unprocessable_entity if diff_file.binary?

    # Fetch post-commit blob for syntax highlighting of context lines
    new_blob = @repo.repository.blob_at(sha, path)
    return render json: { error: "blob not found" }, status: :not_found unless new_blob

    new_file_lines = new_blob.data.to_s.lines

    # Syntax-highlight the full file; produces one <span>…</span> per line
    hl_lines = begin
      Gitskiff::Highlight.new(::File.basename(path), new_blob.data, line_numbers: false)
                         .highlight(new_blob.data, continue: false, plain: false)
                         .lines.map { |l| l.chomp.html_safe }
    rescue StandardError
      new_file_lines.map { |l| ERB::Util.html_escape(l.chomp) }
    end

    # Index diff lines by their position in the new file.
    # new_line_index[n] => :add or :ctx (with rich_text)
    # del_before[n]     => array of removed lines that appear before new line n
    dl_by_new = {}
    del_before = Hash.new { |h, k| h[k] = [] }
    pending_del = []

    diff_file.highlighted_diff_lines.each do |dl|
      next if dl.meta?
      rich = dl.diff_line_content
      if dl.removed?
        pending_del << rich
      elsif dl.added?
        # flush pending deletions before this add position
        del_before[dl.new_line].concat(pending_del)
        pending_del = []
        dl_by_new[dl.new_line] = { type: :add, rich: }
      else
        # context line — flush pending deletions before this position
        del_before[dl.new_line].concat(pending_del)
        pending_del = []
        dl_by_new[dl.new_line] = { type: :ctx, rich: }
      end
    end
    # Any trailing deletions (at end of file) attach after last new line
    trailing_del = pending_del

    unified_rows = []
    split_left   = []
    split_right  = []

    new_file_lines.each_with_index do |_raw, idx|
      new_n = idx + 1

      # Emit any removed lines that precede this new line
      (del_before[new_n] || []).each do |rich|
        unified_rows << "<tr class=\"diff-row-del\"><td class=\"diff-ln\"></td><td class=\"diff-ln\"></td><td class=\"diff-code\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
        split_left   << "<tr class=\"diff-split-del\"><td class=\"diff-split-ln diff-split-ln-l\"></td><td class=\"diff-split-code diff-split-code-l\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
        split_right  << "<tr><td class=\"diff-split-ln\" style=\"background:#fafafa;border-right-color:#d0d7de\"></td><td class=\"diff-split-code\" style=\"background:#fafafa\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\"> </span></td></tr>"
      end

      entry = dl_by_new[new_n]
      if entry&.dig(:type) == :add
        rich = entry[:rich]
        unified_rows << "<tr class=\"diff-row-add\"><td class=\"diff-ln\"></td><td class=\"diff-ln\">#{new_n}</td><td class=\"diff-code\"><span class=\"diff-marker\">+</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
        split_left   << "<tr><td class=\"diff-split-ln\" style=\"background:#fafafa;border-right-color:#d0d7de\"></td><td class=\"diff-split-code\" style=\"background:#fafafa\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\"> </span></td></tr>"
        split_right  << "<tr class=\"diff-split-add\"><td class=\"diff-split-ln diff-split-ln-r\">#{new_n}</td><td class=\"diff-split-code diff-split-code-r\"><span class=\"diff-marker\">+</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
      else
        ctx_rich = hl_lines[idx] || ERB::Util.html_escape(new_file_lines[idx]&.chomp.to_s)
        unified_rows << "<tr class=\"diff-row-ctx\"><td class=\"diff-ln\">#{new_n}</td><td class=\"diff-ln\">#{new_n}</td><td class=\"diff-code\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{ctx_rich}</span></td></tr>"
        split_left   << "<tr class=\"diff-split-ctx\"><td class=\"diff-split-ln diff-split-ln-l\">#{new_n}</td><td class=\"diff-split-code diff-split-code-l\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{ctx_rich}</span></td></tr>"
        split_right  << "<tr class=\"diff-split-ctx\"><td class=\"diff-split-ln diff-split-ln-r\">#{new_n}</td><td class=\"diff-split-code diff-split-code-r\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\">#{ctx_rich}</span></td></tr>"
      end
    end

    trailing_del.each do |rich|
      unified_rows << "<tr class=\"diff-row-del\"><td class=\"diff-ln\"></td><td class=\"diff-ln\"></td><td class=\"diff-code\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
      split_left   << "<tr class=\"diff-split-del\"><td class=\"diff-split-ln diff-split-ln-l\"></td><td class=\"diff-split-code diff-split-code-l\"><span class=\"diff-marker\">-</span><span class=\"diff-code-inner\">#{rich}</span></td></tr>"
      split_right  << "<tr><td class=\"diff-split-ln\" style=\"background:#fafafa;border-right-color:#d0d7de\"></td><td class=\"diff-split-code\" style=\"background:#fafafa\"><span class=\"diff-marker\"> </span><span class=\"diff-code-inner\"> </span></td></tr>"
    end

    render json: { unified_html: unified_rows.join, split_html_l: split_left.join, split_html_r: split_right.join }
  end

  # GET /:owner/:repo_path/commits/*ref
  def index
    @ref        = params[:ref].presence || @repo.default_branch
    @page       = (params[:page] || 1).to_i
    per_page    = 35
    @author     = params[:author].presence
    @since      = params[:since].presence
    @until      = params[:until].presence

    after_time  = @since.present? ? (Time.zone.parse(@since) rescue nil) : nil
    before_time = @until.present? ? (Time.zone.parse(@until).end_of_day rescue nil) : nil

    filter_opts = {
      limit:  per_page,
      offset: (@page - 1) * per_page,
      author: @author,
      after:  after_time,
      before: before_time
    }.compact

    @commits = @repo.repository.commits(@ref, **filter_opts) || []

    count_opts = { ref: @ref, author: @author, after: after_time, before: before_time }.compact
    total_count  = @repo.repository.raw_repository.count_commits(count_opts)
    @total_pages = [(total_count.to_f / per_page).ceil, 1].max

    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  private

  def set_ref
    @ref = params[:ref].presence || @repo.default_branch
  end
end
