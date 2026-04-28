# frozen_string_literal: true

module Gitskiff
  class RepositoryArchive
    attr_reader :repo, :commit_id, :format, :expected_path

    def initialize(repo, commit_id, format, expected_path = nil)
      @repo = repo
      @commit_id = commit_id
      @format = format
      @expected_path = expected_path
    end

    def archive
      return unless unarchived?

      @repo.repository.raw_repository.archive(commit_id, prefix, format, expected_path)
      Rails.cache.delete(jid_cache_key)
    end

    def archive_async
      Rails.cache.fetch(jid_cache_key, expires_in: 60.seconds) do
        RepositoryArchiveWorker.perform_async(repo.id, commit_id, prefix, format, expected_path)
      end
    end

    def filename(ref, expected_path = nil)
      if expected_path.present?
        (repo.path_with_namespace + '-' + ref + '-' + expected_path + '.' + format).gsub('/', '-')
      else
        (repo.path_with_namespace + '-' + ref + '.' + format).gsub('/', '-')
      end
    end

    def archive_path
      @archive_path ||= repo.repository.raw_repository.archive_path(commit_id, format, expected_path)
    end

    def unarchived?
      !archived? && !archiving?
    end

    def queue?
      !!Rails.cache.read(jid_cache_key)
    end

    def archiving?
      File.exist?(archiving_path)
    end

    def archived?
      File.exist?(archive_path)
    end

    def captcha=(captcha)
      Rails.cache.write(captcha_cache_key(captcha), true, expires_in: 1.hour)
    end

    def captcha?(captcha)
      Rails.cache.read(captcha_cache_key(captcha))
    end

    def expire_captcha(captcha)
      Rails.cache.delete(captcha_cache_key(captcha))
    end

    private

    def captcha_cache_key(captcha)
      [ 'repo', repo.id, 'archive', 'captcha', captcha ].join(':')
    end

    def jid_cache_key
      [ 'repo', repo.id, 'archive', commit_id, 'format', format ].join(':')
    end

    def prefix
      repo.path
    end

    def archiving_path
      archive_path + '.archiving'
    end
  end
end
