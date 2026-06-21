# frozen_string_literal: true

module Repos
  module Wikis
    # Handles initialization of a Repo's built-in wiki (WikiSpace + bare git repo).
    class InitService
      attr_reader :repo, :current_user

      def initialize(repo, current_user)
        @repo         = repo
        @current_user = current_user
      end

      # Initialize WikiSpace record + git repo + Home.md. Idempotent.
      # Returns [wiki_space, error_message].
      def init_wiki
        wiki_space, error = ensure_wiki_space
        return [ nil, error ] if error

        unless wiki_space.wiki.exists?
          begin
            wiki_space.wiki.repository.remove rescue nil
            wiki_space.create_doc
          rescue => ex
            Gitskiff::AppLogger.info "#{self.class.name}#init_wiki: #{ex.message}"
            wiki_space.destroy
            return [ nil, I18n.t('wikis.errors.init_failed') ]
          end
        end

        [ wiki_space, nil ]
      end

      # Initialize WikiSpace record + bare git repo only — no Home.md commit.
      # Returns [wiki_space, error_message].
      def init_repo_only
        wiki_space, error = ensure_wiki_space
        return [ nil, error ] if error

        unless wiki_space.wiki.exists?
          begin
            wiki_space.wiki.repository.remove rescue nil
            wiki_space.wiki.create_repository
          rescue => ex
            Gitskiff::AppLogger.info "#{self.class.name}#init_repo_only: #{ex.message}"
            wiki_space.destroy
            return [ nil, I18n.t('wikis.errors.init_failed') ]
          end
        end

        [ wiki_space, nil ]
      end

      private

      def ensure_wiki_space
        unless RepoPolicy.new(current_user, repo).write_wiki?
          return [ nil, I18n.t('wikis.errors.no_permission') ]
        end

        wiki_space = WikiSpace.init_for_repo(repo, creator_id: current_user.id)
        return [ nil, I18n.t('wikis.errors.init_failed') ] if wiki_space.nil?

        [ wiki_space, nil ]
      end
    end
  end
end
