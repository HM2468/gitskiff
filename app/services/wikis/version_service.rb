# encoding: utf-8

module Wikis
  class VersionService < Service::Base
    include CommitsHelper
    def versions
      page = (params[:page] || 1).to_i
      limit = 20
      options = {
        limit:,
        offset: (page - 1) * limit
      }

      commits = gollum_wiki.versions(options)
      commit_count = gollum_wiki.commit_count
      cache_author = {}
      commits = commits.collect do |commit|
        author_email = commit.author_email
        if author_email.present? && cache_author[author_email].blank?
          cache_author[author_email] = commit_person_data(commit, avatar: true, size: 32, source: :author)
        end
        {
          version_id: commit.id,
          message: commit.message,
          author: cache_author[author_email],
          date: commit.committed_date
        }
      end
      [ commits, commit_count ]
    end

    def commit(commit_id)
      commit = gollum_wiki.commit(commit_id)
      parent_id = commit.parent_id
      commit_data = commit_wiki_page(commit)
      diffs_data = commit.diffs.collect do |diff|
        cur_page = gollum_wiki.get_wiki_page(diff.new_path, sha: commit_id) if !diff.deleted_file?
        prev_page = gollum_wiki.get_wiki_page(diff.new_path, sha: parent_id) if !diff.new_file?
        cur_content = cur_page.content if cur_page
        prev_content = prev_page.content if prev_page
        next if diff.deleted_file? && cur_content == prev_content
        {
          new_file: diff.new_file?,
          renamed_file: diff.renamed_file?,
          deleted_file: diff.deleted_file?,
          new_path: diff.new_path,
          old_path: diff.old_path,
          cur_commit_id: commit_id.to_s[0, 10],
          prev_commit_id: parent_id.to_s[0, 10],
          cur_content:,
          prev_content:
        }
      end

      commit_data.merge(diffs: diffs_data.compact)
    end

    def reset(commit_id, path, content)
      return false if path.blank?
      if gollum_wiki.reset_page(current_user, commit_id, path, content) == :update
        file_path = Wiki.strip_extname(path)
        wiki_sort = WikiSort.create_by_path(file_path, @wiki_info)
        wiki_data = wiki_sort.wiki_data
        wiki_data.update(content:) if wiki_data.present?
      end
      @wiki_info.update(last_updated_at: Time.current)
    end
  end
end
