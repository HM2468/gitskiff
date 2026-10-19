# frozen_string_literal: true

module Gitskiff
  module CodeOwners
    class Matcher
      CODEOWNERS_PATHS = [
        '.gitskiff/CODEOWNERS',
        'CODEOWNERS',
        'docs/CODEOWNERS'
      ].freeze

      MAX_FILE_SIZE = 3 * 1024 * 1024
      CodeOwnersFileNotFound = Class.new(StandardError)

      def initialize(repo, commit_id)
        GitObject.commit_id!(commit_id)

        @repo, @commit_id = repo, commit_id

        unless access_feature?
          Rails.logger.warn "CodeOwners::Matcher: CodeOwners feature not enabled for repo #{@repo.id}"
          raise CodeOwnersFileNotFound, 'CodeOwners feature not enabled'
        end

        @repository = @repo.repository

        unless @repository.exists?
          Rails.logger.warn "CodeOwners::Matcher: Repository does not exist for repo #{@repo.id}"
          raise CodeOwnersFileNotFound, 'Repository does not exist'
        end

        set_file
      end

      def blob_owners(path)
        describe = owner_describe(path)
        return nil unless describe.present?

        owner_patterns = describe.fetch(:owners, [])
        users = owner_patterns.map do |pattern|
          search_repo_member_by(pattern)
        end
        users.reject! { |u| u.nil? }
        return nil if users.empty?

        {
          users:,
          rule_regex: describe.fetch(:rule_regex),
          line_num: describe.fetch(:line_num),
          file_path: @file_path,
          commit_id: @commit_id
        }
      end

      def owners(path)
        describe = owner_describe(path)
        return [] unless describe.present?

        owner_patterns = describe.fetch(:owners, [])
        code_owners = owner_patterns.map do |pattern|
          {
            user: search_repo_member_by(pattern),
            rule_regex: describe.fetch(:rule_regex),
            line_num: describe.fetch(:line_num),
            file_path: @file_path,
            commit_id: @commit_id
          }
        end

        code_owners.reject! { |owner| owner[:user].nil? }
        code_owners
      end

      private

      def access_feature?
        Setting.access_codeowner?(@repo.id)
      end

      def owner_describe(path)
        path = "/#{path}" unless path.start_with?('/')

        matcher.owner_describe(path)
      end

      def matcher
        @matcher ||= Gitskiff::CodeOwners::Parser::File.new(@file_data)
      end

      def set_file
        @file_data, @file_path = Rails.cache.fetch(cache_key(:data)) do
          codeowner_file
        end

        if @file_data.nil? || @file_path.nil?
          Rails.logger.warn "CodeOwners::Matcher: No CODEOWNERS file found for repo #{@repo.id}, commit #{@commit_id}"
          raise CodeOwnersFileNotFound, "No CODEOWNERS file found in commit #{@commit_id}"
        end
      end

      def codeowner_file
        items = CODEOWNERS_PATHS.map { |path| [ @commit_id, path ] }

        # Rails.logger.debug "CodeOwners::Matcher: Looking for CODEOWNERS files in commit #{@commit_id}"
        # Rails.logger.debug "CodeOwners::Matcher: Search paths: #{CODEOWNERS_PATHS.join(', ')}"

        begin
          blobs = @repository.blobs_at(items, blob_size_limit: MAX_FILE_SIZE + 1)
          # Rails.logger.debug "CodeOwners::Matcher: Found #{blobs.size} blobs"

          return [ nil, nil ] if blobs.blank?

          blobs.each do |blob|
            # Rails.logger.debug "CodeOwners::Matcher: Checking blob #{blob.path}, size: #{blob.size}"
            return [ nil, nil ] if blob.size > MAX_FILE_SIZE
            return [ blob.data, blob.path ]
          end
        rescue => e
          Rails.logger.error "CodeOwners::Matcher: Error finding CODEOWNERS file: #{e.message}"
          Rails.logger.error "CodeOwners::Matcher: Backtrace: #{e.backtrace.first(5).join("\n")}"
          [ nil, nil ]
        end
      end

      def cache_key(field)
        [
          'repo_codeowners',
          field,
          @repo.id,
          @commit_id
        ]
      end

      def search_repo_member_by(pattern)
        case pattern
        when username_pattern_regex
          find_user_by_username(pattern)
        when email_pattern_regex
          find_user_by_email(pattern)
        else
          nil
        end
      end

      def find_user_by_username(pattern)
        username = pattern.gsub('@', '')
        repo_users.find_by(username:)
      end

      def find_user_by_email(pattern)
        repo_users.joins(:emails).find_by(emails: { email: pattern, state: 1 })
      end

      def repo_users
        if @repo.team.present?
          @repo.team.users.where(team_members: { active: true })
        else
          User.joins(:repo_members).where(repo_members: { repo_id: @repo.id })
        end
      end

      def username_pattern_regex
        @username_pattern_regex ||= Gitskiff::Regex.codeowner_username_regex
      end

      def email_pattern_regex
        @email_pattern_regex ||= Gitskiff::Regex.email_regex
      end
    end
  end
end
