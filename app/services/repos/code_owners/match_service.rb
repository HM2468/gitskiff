# frozen_string_literal: true

module Repos
  module CodeOwners
    # Resolves the set of code owners responsible for the files changed in a pull request.
    #
    # Walks each changed file path through the CODEOWNERS matcher and de-duplicates
    # owners that appear in multiple rules (keeping the rule with the highest line number,
    # which takes precedence in CODEOWNERS semantics).
    #
    # Returns [] when:
    #   - The CODEOWNERS feature is disabled for this repo
    #   - No CODEOWNERS file exists at the target branch
    #
    # Usage:
    #   owners = Repos::CodeOwners::MatchService.new(pull_request).fetch
    #   # => [{ user: <User>, line_num: 12, pattern: '*.rb' }, ...]
    class MatchService
      def initialize(pull_request)
        @pull_request = pull_request
      end

      def fetch
        return [] unless Setting.access_codeowner?(@pull_request.repo_id)

        deduplicate(all_owners)
      rescue Gitskiff::CodeOwners::Matcher::CodeOwnersFileNotFound
        []
      end

      private

      def all_owners
        return [] if matcher.nil?

        @pull_request.changed_file_paths.each_with_object([]) do |path, owners|
          owners.concat(matcher.owners(path))
        end
      end

      # When the same user appears via multiple rules, keep only the last-matching rule
      # (highest line number), which is the effective CODEOWNERS precedence.
      def deduplicate(owners)
        owners.group_by { |o| o[:user].id }.filter_map do |_uid, entries|
          entries.max_by { |e| e[:line_num] }
        end
      end

      def matcher
        return nil if @pull_request.target_branch_sha.blank?

        @matcher ||= Gitskiff::CodeOwners::Matcher.new(
          @pull_request.repo,
          @pull_request.target_branch_sha
        )
      rescue Gitskiff::CodeOwners::Matcher::CodeOwnersFileNotFound, ArgumentError => ex
        Rails.logger.warn("Repos::CodeOwners::MatchService: failed for PR #{@pull_request.id}: #{ex.message}")
        nil
      end
    end
  end
end
