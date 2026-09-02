# encoding: utf-8

module DiffJsonHelper
  include ApplicationHelper, CommitsHelper, TreeHelper

  def base_diffs_stats_and_file_data(diff_files, options = {})
    is_change_to_large = change_to_large?(diff_files)
    is_overflow = if options[:diff_type] == :pull_request
                    options[:pull_request].diffs_overflow?
                  else
                    diff_files.overflow?
                  end

    {
      count: diff_files.size,
      limit_diff_files_size: Commit::DIFF_HARD_LIMIT_FILES,
      is_overflow:,
      is_change_to_large:,
      added_lines: diff_files.sum(&:added_lines),
      removed_lines: diff_files.sum(&:removed_lines)
    }
  end

  def diffs_stats_and_file_data(diff_files, options = {})
    base_diffs_stats_and_file_data(diff_files, options).merge({ diffs: diffs_data(diff_files, options) })
  end

  def display_diffs_stats_and_file_data(diff_files, options = {})
    base_diffs_stats_and_file_data(diff_files, options).merge({ diffs: display_diffs_data(diff_files, options) })
  end

  def diff_position_json(diff_position)
    {
      statistic: file_statistic(diff_position),
      head: diff_head(diff_position),
      content: diff_position.position.highlighted_context.as_json
    }
  end

  def as_to_solve_data(diff_position, comments)
    result = diff_position_json(diff_position)
    result.merge!(
      {
        outdated: diff_position.outdated?,
        diff_position_id: diff_position.id,
        resolved_state: diff_position.resolved_state,
        created_at: diff_position.created_at.to_i,
        position: diff_position.attrs.merge(updated_at: diff_position.updated_at),
        item_kind: 'diff_position'
      }
    )
    result[:comment] = comments if comments.present?
    if diff_position.resolved_state
      result[:resolved_user] = UserSerializer.new(current_user:, current_team: @team, thumb: 60).represent(diff_position.resolved_user)
      result[:resolved_user][:remark] = @team&.find_member_in_cached(user_id: diff_position.resolved_user.id)&.remark
    end

    if diff_position.author_id.present?
      result[:author] = UserSerializer.new(current_user:, current_team: @team, thumb: 60).represent(diff_position.author)
      result[:author][:remark] = @team&.find_member_in_cached(user_id: diff_position.author.id)&.remark
      result[:repo_role] = diff_position.repo.try('human_brief_role', diff_position.author)
    end

    result
  end

  def pr_diff_position_to_solve(diff_position_scope, root_comments)
    result = diff_position_scope.map do |dp|
      dp_comments = []
      root_comments.each do |note|
        if note[:diff_position_id].present? && note[:diff_position_id] == dp.id
          dp_comments << note
        end
      end

      next if dp_comments.empty?
      as_to_solve_data(dp, dp_comments)
    end

    result.reject! { |item| item.nil? }
    result
  end

  def display_diffs_data(diff_files, options = {})
    diffs_data(diff_files, options)
  end

  def diffs_data(diff_files, options = {})
    source, source_branch = [ options[:pull_request].source, options[:pull_request].source_branch ] if options[:pull_request]

    if options[:pull_request]
      codeowner_matcher = begin
                            Gitskiff::CodeOwners::Matcher.new(options[:pull_request].repo, options[:pull_request].target_branch_sha)
                          rescue Gitskiff::CodeOwners::Matcher::CodeOwnersFileNotFound, ArgumentError => e
                            Rails.logger.warn "DiffJsonHelper: Failed to create codeowner matcher for PR #{options[:pull_request].id}: #{e.message}"
                            nil
                          end
    else
      codeowner_matcher = nil
    end

    diff_files.map do |diff_file|
      next unless diff_file.blob

      edit_blob_path = repo_edit_blob_path(source, "#{source_branch}/#{diff_file.file_path}") if source
      delete_blob_path = repo_delete_blob_path(source, "#{source_branch}/#{diff_file.file_path}") if source
      res = {
        old_blob_id: diff_file.old_blob&.id,
        new_blob_id: diff_file.new_blob&.id,
        edit_path: edit_blob_path,
        delete_path: delete_blob_path,
        statistic: file_statistic(diff_file),
        head: diff_head(diff_file),
        content: diff_content(diff_file, options),
        added_lines: diff_file.added_lines,
        removed_lines: diff_file.removed_lines,
        diff_file_loc: diff_file.loc,
        old_file_loc: diff_file.old_blob&.loc.to_i,
        new_file_loc: diff_file.new_blob&.loc.to_i,
        blob_excerpt_path: repo_blob_excerpt_path(
          @repo,
          diff_file.content_sha,
          path: diff_file.file_path,
          old_stn: nil,
          new_stn: nil,
          count: nil,
          direction: nil
        )
      }

      if codeowner_matcher.present?
        blob_owners = codeowner_matcher.blob_owners(diff_file.file_path)
        if blob_owners.present?
          code_owners = blob_owners[:users].map do |owner|
            {
              name: "@#{owner.nickname(current_user, @team)}",
              url: user_profile_path(owner)
            }
          end
          res[:code_owners] = {
            users: code_owners,
            line_num: blob_owners[:line_num],
            file_path: blob_owners[:file_path],
            file_url: repo_blob_path(@repo, tree_join(blob_owners[:commit_id], "/#{blob_owners[:file_path]}"), anchor: "L#{blob_owners[:line_num]}")
          }
        end
      end

      res
    end.compact
  end

  # TODO: Use Grape::Entity
  def diff_content(diff_file, options = {})
    if !diff_file.binary?
      if diff_file.too_large?
        { code: -2, msg: 'Too many differences', url: repo_blob_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)) }

      elsif diff_file.collapsed? || diff_file.deleted_file?
        message = if diff_file.collapsed?
                    'Significant differences collapsed'

                  elsif diff_file.deleted_file?
                    'The file has been removed and the differences have been collapsed'

                  end

        if options[:diff_type] == :pull_request
          parameters = {
            old_path: diff_file.old_path,
            new_path: diff_file.new_path,
            file_identifier: diff_file.file_identifier,
            format: :diff
          }
          if options[:pull_request].persisted?
            url = diff_for_path_repo_pull_request_path(@repo, options[:pull_request], parameters)
          else
            parameters[:from] = options[:pull_request].diff_refs.start_sha
            parameters[:to] = options[:pull_request].diff_refs.head_sha
            url = diff_for_path_repo_compare_index_path(@repo, parameters)
          end
          { code: 1, msg: message, url: }
        elsif options[:diff_type] == :commit
          { code: 1, msg: message,
                   url: diff_for_path_repo_commit_path(
                     @repo, options[:commit],
                     old_path: diff_file.old_path,
                     new_path: diff_file.new_path,
                     file_identifier: diff_file.file_identifier,
                     format: :diff
                   ) }
        elsif options[:diff_type] == :compare
          { code: 1, msg: message,
                   url: diff_for_path_repo_compare_index_path(
                     @repo,
                     file_identifier: diff_file.file_identifier,
                     from: options[:from],
                     to: options[:to],
                     old_path: diff_file.old_path,
                     new_path: diff_file.new_path,
                     format: :diff
                   ) }
        else
          { code: -2, msg: 'Too many differences', url: repo_blob_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)) }

        end
      else
        if defined?(params) && params.try(:[], 'view') == 'parallel'
          diff_text = parallel_diff_text(diff_file)
        else
          diff_text = each_diff_text(diff_file)
        end
        { code: 0, text: diff_text }
      end
    elsif diff_file.blob.image?
      { code: 0, image: diff_image(diff_file) }
    else
      { code: -1, msg: 'Cannot preview this file' }

    end
  end

  def diff_image(diff_file)
    if diff_file.renamed_file? || diff_file.new_file? || diff_file.deleted_file?
      {
        type: 1,
        url: repo_tree_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)),
        src: repo_raw_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)),
        size: diff_file.blob.size
      }
    else
      {
        type: 2,
        old: {
          url: repo_tree_path(@repo, tree_join(diff_file.old_content_sha, diff_file.old_path)),
          src: repo_raw_path(@repo, tree_join(diff_file.old_content_sha, diff_file.old_path)),
          size: diff_file.old_blob.size
        },
        new: {
          url: repo_tree_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)),
          src: repo_raw_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)),
          size: diff_file.blob.size
        }
      }
    end
  end

  def each_diff_text(diff_file)
    diff_file.highlighted_diff_lines.map do |line|
      type = line.type
      case type
      when 'match'
        type, old_line, new_line, line_content = 'match', '...', '...', line.rich_text
      when 'old-nonewline', 'new-nonewline'
        type, old_line, new_line, line_content = 'match', '', '', line.rich_text
      else
        old_line = { line_num: line.old_line || '', line_code: line.line_code }
        new_line = { line_num: line.new_line || '', line_code: line.line_code }
        line_content = line.diff_line_content
      end
      { type:, old_line:, new_line:, line_content: }
    end
  end

  def parallel_diff_text(diff_file)
    diff_file.parallel_diff_lines.as_json
  end

  def file_statistic(diff_file)
    if diff_file.is_a?(DiffPosition)
      path = if diff_file.new_path != diff_file.old_path
        "#{diff_file.old_path} -> #{diff_file.new_path}"
             else
        diff_file.new_path
             end
      return { type: 'diff_position', path:, old_path: diff_file.old_path, new_path: diff_file.new_path, viewed: false }
    elsif diff_file.deleted_file?
      type = 'deleted_file'
      path = diff_file.old_path
    elsif diff_file.renamed_file?
      type = 'renamed_file'
      path = "#{diff_file.old_path} -> #{diff_file.new_path}"
    elsif diff_file.new_file?
      type = 'new_file'
      path = diff_file.new_path
    else
      type = 'edit_file'
      path = diff_file.new_path
    end
    { type:, path:, old_path: diff_file.old_path, new_path: diff_file.new_path, viewed: false }
  end

  def diff_head(diff_file)
    if diff_file.is_a?(DiffPosition)
      {
        type: 'diff_position',
        name: diff_file.new_path.split('/').last
      }
    elsif diff_file.submodule?
      {
        type: 'submodule',
        name: diff_file.blob.name,
        url: @repo.repository.submodule_links.for(diff_file.blob, diff_file.content_sha)&.web
      }
    else
      name = diff_file.new_path
      if diff_file.mode_changed?
        name += "  #{diff_file.a_mode} → #{diff_file.b_mode}"
      end
      {
        type: diff_file.deleted_file? ? 'deleted_file' : 'none_deleted_file',
        name:,
        url: repo_blob_path(@repo, tree_join(diff_file.content_sha, diff_file.new_path)),
        commit_id: diff_file.content_sha,
        commit_short_id: diff_file.content_sha[0, 7]
      }
    end
  end
end
