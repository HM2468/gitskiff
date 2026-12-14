# frozen_string_literal: true

module Gitskiff
  module PathRegex
    # Reserved path constants

    TOP_LEVEL_ROUTES = %w[-].freeze

    # Top-level routes in active use — cannot be used as a namespace/username
    REGISTERED_TOP_LEVEL_ROUTES = %w[
      admin
      api
      api_docs
      auth
      cancel
      dashboard
      edit
      error
      healthz
      images
      keys
      namespaces
      locale
      login
      logout
      manual
      oauth
      password
      preview
      profile
      repos
      signup
      teams
      uploads
      verification
    ].freeze

    # Reserved sub-paths under /:namespace/:repo_path/
    REPO_WILDCARD_ROUTES = %w[
      -
      blob
      branches
      commit
      commit_file
      commits
      compare
      contributors
      diffs
      files
      git-receive-pack
      git-upload-pack
      info
      logs_tree
      new_file
      pull
      pulls
      raw
      refs
      releases
      settings
      tags
      tree
      upload_files
    ].freeze

    # Reserved sub-paths under /:namespace/
    GROUP_ROUTES = %w[
      - activities code_activity dashboard home kb knowledge_base members
      pull_requests repos settings sprint_tickets sprints tickets trends workspaces
    ].freeze

    ILLEGAL_REPO_PATH_WORDS    = (REPO_WILDCARD_ROUTES | GROUP_ROUTES).freeze
    ILLEGAL_REPO_PATH_SUFFIXES = %w[.git .wiki .code .team].freeze
    ILLEGAL_GROUP_PATH_WORDS   = ILLEGAL_REPO_PATH_WORDS

    # Words that cannot be used as a namespace or username
    RESERVED_NAMESPACE_PATHS = (TOP_LEVEL_ROUTES | REGISTERED_TOP_LEVEL_ROUTES).freeze

    # Deepest namespace nesting a route or path may have
    MAX_NAMESPACE_ANCESTORS = 5

    # Strips the whitespace and (?# comments) of an extended-mode pattern, so
    # the multi-line definitions below compile to plain single-line regexes
    def self.single_line(regex)
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end
    private_class_method :single_line

    # One namespace or repo path segment
    PATH_SEGMENT = '[a-zA-Z0-9_\-\.]+'

    # Namespace / repo routes

    ROOT_NAMESPACE_ROUTE = single_line %r{
      (?!(#{Regexp.new(Regexp.union(TOP_LEVEL_ROUTES).source, Regexp::IGNORECASE)})/)
      (?:#{PATH_SEGMENT})
    }x

    FULL_NAMESPACE_ROUTE = single_line %r{
      #{ROOT_NAMESPACE_ROUTE}
      (?:
        /
        (?!#{Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)}/)
        (?:#{PATH_SEGMENT})
      ){,#{MAX_NAMESPACE_ANCESTORS}}
    }x

    REPO_ROUTE = single_line %r{
      (?!(#{Regexp.new(Regexp.union(ILLEGAL_REPO_PATH_WORDS).source, Regexp::IGNORECASE)})/)
      (?:#{PATH_SEGMENT})
    }x

    FULL_REPO_ROUTE = single_line %r{
      #{ROOT_NAMESPACE_ROUTE}
      (
        (?:
          /
          (?:#{PATH_SEGMENT})
        )
        |
        (?:
          /
          (?!#{Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)}/)
          (?:#{PATH_SEGMENT})
        ){1,#{MAX_NAMESPACE_ANCESTORS}}
        (?:
          /
          (#{REPO_ROUTE})
        )
      )
    }x

    # A full path with a trailing slash ("group/sub/"), see AbstractPathValidator
    FULL_NAMESPACE_PATH = %r{\A#{FULL_NAMESPACE_ROUTE}/\z}
    FULL_REPO_PATH      = %r{\A#{FULL_REPO_ROUTE}/\z}

    NAMESPACE_FORMAT = /\A(?:#{PATH_SEGMENT})\z/
    REPO_PATH_FORMAT = /\A(?:#{PATH_SEGMENT})\z/

    NAMESPACE_FORMAT_MESSAGE = "can contain only letters, digits, '_', '-' and '.'. " \
                               "Cannot start with '-' or end in '.', '.git' or '.atom'."
    REPO_PATH_FORMAT_MESSAGE = "can contain only letters, digits, '_', '-' and '.'. " \
                               "Cannot start with '-', end in '.git' or end in '.atom'"

    # Path formats

    NAMESPACE_PATH = /\A[a-zA-Z.][a-zA-Z0-9_\-.]{1,190}\z/
    REPO_PATH      = /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/
    FRONT_PATH     = /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)[a-zA-Z.][a-zA-Z0-9_\-]*\z/
    BLOB_PATH      = /[^\0]+/

    USERNAME           = /\A#{PATH_SEGMENT}\z/
    CODEOWNER_USERNAME = /^@#{PATH_SEGMENT}\z/

    # Git ref

    GIT_REFERENCE = single_line %r{
      (?!
         (?# doesn't begins with)
         \/|                    (?# rule #6)
         (?# doesn't contain)
         .*(?:
            [\/.]\.|            (?# rule #1,3)
            \/\/|               (?# rule #6)
            @\{|                (?# rule #8)
            \\                  (?# rule #9)
         )
      )
      [^\000-\040\177~^:?*\[]+  (?# rule #4-5)
      (?# doesn't end with)
      (?<!\.lock)               (?# rule #1)
      (?<![\/.])                (?# rule #6-7)
    }x
  end
end
