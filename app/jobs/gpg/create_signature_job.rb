# frozen_string_literal: true

class Gpg::CreateSignatureJob < ApplicationJob
  queue_as :create_gpg_signature
  sidekiq_options retry: false

  def perform(commit_shas, repo_id, type)
    return if commit_shas.empty?
    return unless repo = Repo.find_by(id: repo_id)

    commits = if type == 'commit'
                gpg_commits(repo, commit_shas)
              else
                gpg_tags(repo, commit_shas)
              end

    commits.each do |commit|
      begin
        commit.signature
      rescue => e
        Gitskiff::AppLogger.info "Failed to create signature for commit #{commit.id}. Error: #{e.message}"
      end
    end
  end

  private

  def gpg_commits(repo, commit_shas)
    commits = repo.repository.commits_by(oids: commit_shas)
    commits.map! { |commit| Gitskiff::Gpg::Signatures::Commit.new(commit) }
  end

  def gpg_tags(repo, commit_shas)
    tags = repo.repository.tags_by(oids: commit_shas)
    tags.map! { |commit| Gitskiff::Gpg::Signatures::Tag.new(commit, repo) }
  end
end
