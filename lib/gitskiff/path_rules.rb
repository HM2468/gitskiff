# frozen_string_literal: true

module Gitskiff
  # Names and suffixes a namespace or repository path may not use. The shape of
  # a path is a pattern of Gitskiff::Regex (NAMESPACE_PATH, REPO_PATH).
  module PathRules
    # Words that cannot be used as a namespace or username: the top-level routes
    RESERVED_NAMESPACE_PATHS = %w[
      - admin api api_docs auth cancel dashboard edit error healthz images keys
      locale login logout manual namespaces oauth password preview profile repos
      quick_navigation_menu signup teams uploads verification
    ].freeze

    # Sub-paths under /:namespace/:repo_path/
    REPO_SUBPATHS = %w[
      - blob branches commit commit_file commits compare contributors diffs files
      git-receive-pack git-upload-pack info logs_tree new_file pull pulls raw refs
      releases settings tags tree upload_files
    ].freeze

    # Sub-paths under /:namespace/
    NAMESPACE_SUBPATHS = %w[
      - activities code_activity dashboard home kb knowledge_base members
      pull_requests repos settings sprint_tickets sprints tickets trends workspaces
    ].freeze

    # Words that cannot be used as a repository path
    RESERVED_REPO_PATHS = (REPO_SUBPATHS | NAMESPACE_SUBPATHS).freeze

    FORBIDDEN_REPO_SUFFIXES = %w[.git .code .team].freeze

    REPO_PATH_FORMAT_MESSAGE = "can contain only letters, digits, '_', '-' and '.'. " \
                               "Cannot start with '-', end in '.git' or end in '.atom'"

    # The checks below ignore case

    def self.reserved_namespace_path?(path)
      RESERVED_NAMESPACE_PATHS.include?(path.downcase)
    end

    def self.reserved_repo_path?(path)
      RESERVED_REPO_PATHS.include?(path.downcase)
    end

    # The forbidden suffixes `path` ends with
    def self.forbidden_repo_suffixes(path)
      normalized = path.downcase
      FORBIDDEN_REPO_SUFFIXES.select { |suffix| normalized.end_with?(suffix) }
    end
  end
end
