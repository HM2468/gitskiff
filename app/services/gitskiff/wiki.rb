# frozen_string_literal: true

module Gitskiff
  class Wiki
    class CouldNotCreateWikiError < StandardError; end
    include Gitskiff::PathAdapter

    BRANCH = 'master'

    attr_reader :wiki_space

    delegate :path_with_namespace, to: :wiki_space
    delegate :blob_at, :create_repository, :exists?, :size, :tree,
             to: :repository

    # eg: readme.md -> readme
    # eg: ab/readme.md -> readme
    def self.strip_filename(filename, type = :blob)
      if type == :blob
        File.basename(filename, File.extname(filename))
      else
        File.basename(filename)
      end
    end

    # eg: readme.md -> readme
    # eg: ab/readme.md -> ab/readme
    def self.strip_extname(path)
      filename = strip_filename(path)
      parents  = path.split('/')
      parents.length == 1 ? filename : File.join(parents[0..-2], filename)
    end

    def initialize(wiki_space)
      @wiki_space = wiki_space
    end

    def path
      @path ||= "#{wiki_space.path}.wiki".freeze if wiki_space.repo.present?
    end

    def repository
      @repository ||= GitObject::Repository.new(
        wiki_space.storages,
        wiki_space.disk_path,
        wiki_space.gl_repository,
        path_with_namespace)
    end

    def reload_repository
      @repository = nil
    end

    def init_repo(user)
      unless exists?
        create_repository
        create_home!(user)
      end
      self
    end

    def init_sample_repo(user, options = {})
      unless exists?
        create_repository
        create_sample_home!(user, options)
      end
      self
    end

    def init_demo_repo(user, options = {})
      unless exists?
        create_repository
        create_demo_home!(user, options)
      end
    end

    def ref
      BRANCH
    end

    def create_home!(user)
      create_file(user, 'Home.md', "Welcome to the #{wiki_space.name || 'Gitskiff'} wiki!", message: 'Initial wiki')
    end

    def create_sample_home!(user, options)
      if options.blank?
        create_home!(user)
      else
        title   = options[:title]
        source  = options[:source]
        content = options[:content].presence
        source_path = Rails.root.join(source) if source.present?
        content ||= File.read(source_path) if source_path&.file?
        content ||= "Welcome to the #{wiki_space.name || 'Gitskiff'} wiki!"
        create_file(user, title, content, message: 'Initial wiki')
      end
    end

    def create_demo_home!(user, options)
      if options.blank?
        create_home!(user)
      else
        content = File.read(Rails.root.join(options[:source]))
        create_file(user, options[:title], content, message: 'Initial wiki')
      end
    end

    def pages(version = BRANCH)
      return [] if repository.empty?

      @pages ||= ls_files(version).filter_map do |path|
        wp = WikiPage.new(self, version, path)
        wp if wp.extname.blank? || %w[.md .markdown .json].include?(wp.extname)
      end
    end

    def markdown?(name)
      name =~ /.+\.(mdown|md|mkdn|mdwn|markdown)/i
    end

    def commit(cmt = nil)
      @commit = repository.commit(cmt || BRANCH)
    end

    def last_commit
      repository.commit('HEAD')
    end

    def commit_count
      repository.commit_count(BRANCH)
    end

    def versions(options = {})
      repository.log(options)
    end

    def get_wiki_page(path, sha: BRANCH, type: :blob)
      wp = WikiPage.new(self, sha, path, type:)
      wp if wp.exists?
    end

    def reset_page(user, sha, path, content)
      wiki_page = get_wiki_page(path)
      if wiki_page
        raise Repos::Wikis::ValidationError, 'File content has not changed' if wiki_page.content == content

        message = "Restore #{path} file to #{sha}"
        action  = :update
      else
        message = "Restore file #{path}"
        action  = :create
      end

      multi_action(user, message:, actions: [ { action:, file_path: path, content: } ])
      action
    end

    def create_file(user, path, content, message: nil)
      message ||= "New #{path}"
      multi_action(user, message:, actions: [ { action: :create, file_path: path, content: } ])
    end

    def move_file(user, path, previous_path, message: nil)
      message ||= "Rename #{previous_path} to #{path}"
      multi_action(user, message:, actions: [ { action: :move, file_path: path, previous_path:, infer_content: true } ])
    end

    def update_file(user, path, content, previous_path: nil, message: nil)
      if previous_path && previous_path != path
        message      ||= "Rename #{previous_path} to #{path}"
        action         = :move
        infer_content  = content.nil?
        payload         = { action:, file_path: path, previous_path:, content:, infer_content: }
      else
        message ||= "Update #{path}"
        action    = :update
        payload   = { action:, file_path: path, content: }
      end
      multi_action(user, message:, actions: [ payload ])
    end

    def delete_file(user, path, message: nil)
      message ||= "Delete file #{path}"
      multi_action(user, message:, actions: [ { action: :delete, file_path: path } ])
    end

    def create_dir(user, path, message: nil)
      message ||= "New #{path}"
      multi_action(user, message:, actions: [ { action: :create_dir, file_path: path } ])
    end

    def move_dir(user, path, previous_path, message: nil)
      message ||= "Rename #{previous_path} to #{path}"
      multi_action(user, message:, actions: [ { action: :move_dir, file_path: path, previous_path: } ])
    end

    def delete_dir(user, path, message: nil)
      message ||= "Delete file #{path}"
      multi_action(user, message:, actions: [ { action: :delete_dir, file_path: path } ])
    end

    def multi_action(user, message:, actions:)
      _, _, newrev = repository.multi_action(user, ref_name: GitObject::DEFAULT_REF_NAME, message:, actions:)
      # pages is memoized for reads within a request; a write through the same
      # Wiki object must invalidate it before callers resync their WikiNodes.
      @pages = nil
      newrev
    rescue GitObject::Index::IndexError => ex
      raise CouldNotCreateWikiError, ex.message
    rescue GitObject::CommandError => ex
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{path_with_namespace}, #{ex.message}"
      # A concurrent write already moved the branch out from under this commit
      # (e.g. a double-submitted form, or two tabs editing the same page).
      # Surface it as retryable rather than a generic failure.
      if ex.message.include?('reference does not point to expected object')
        raise CouldNotCreateWikiError, I18n.t('wikis.errors.write_conflict')
      end

      raise CouldNotCreateWikiError, I18n.t('wikis.errors.unexpected_commit_failure')
    end

    private

    def ls_files(sha = BRANCH)
      repository.ls_files(ref)
    end
  end
end
