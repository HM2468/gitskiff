# frozen_string_literal: true

module Gitskiff
  module PathRegex
    extend self

    # All routes that appear on the top level must be listed here.
    # This will make sure that groups cannot be created with these names
    # as these routes would be masked by the paths already in place.
    #
    # Example:
    #   /api/api-repo
    #
    #  the path "api" shouldn't be allowed because it would be masked by `api/*`
    #
    TOP_LEVEL_ROUTES = %w[
      -
    ].freeze

    # Paths actually in use as top-level routes — cannot be used as namespace/username.
    REGISTERED_TOP_LEVEL_ROUTES = %w[
      admin
      api
      auth
      cancel
      dashboard
      edit
      healthz
      images
      keys
      locale
      login
      logout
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
      wiki
    ].freeze

    # NOTE: Do not add new items to this list unless necessary as this will
    # cause conflicts with existing namespaced routes for groups or repos.
    #
    # These are all the paths that follow `/groups/*id/ or `/groups/*group_id`
    # We need to reject these because we have a `/groups/*id` page that is the same
    # as the `/*id`.
    #
    # If we would allow a subgroup to be created with the name "activity" then
    # this group would not be accessible through `/groups/parent/activity` since
    # this would map to the activity-page of its parent.
    GROUP_ROUTES = %w[
      -
      dashboard
      settings
    ].freeze

    ILLEGAL_REPO_PATH_WORDS = REPO_WILDCARD_ROUTES
    ILLEGAL_REPO_PATH_SUFFIXES = %w[.git .wiki .code .team].freeze
    ILLEGAL_GROUP_PATH_WORDS = (REPO_WILDCARD_ROUTES | GROUP_ROUTES).freeze

    # Single source of truth for all paths that cannot be used as a namespace path.
    # Used by Namespace model validation and NamespaceRouteConstraint format check.
    RESERVED_NAMESPACE_PATHS = (TOP_LEVEL_ROUTES | REGISTERED_TOP_LEVEL_ROUTES).freeze

    # The namespace regex is used in JavaScript to validate usernames in the "Register" form. However, Javascript
    # does not support the negative lookbehind assertion (?<!) that disallows usernames ending in `.git` and `.atom`.
    # Since this is a non-trivial problem to solve in Javascript (heavily complicate the regex, modify view code to
    # allow non-regex validations, etc), "NAMESPACE_FORMAT_REGEX_JS" serves as a Javascript-compatible version of
    # "NAMESPACE_FORMAT_REGEX", with the negative lookbehind assertion removed. This means that the client-side validation
    # will pass for usernames ending in `.atom` and `.git`, but will be caught by the server-side validation.
    #
    # PATH_START_CHAR = '[a-zA-Z0-9_\.]'
    # PATH_REGEX_STR = PATH_START_CHAR + '[a-zA-Z0-9_\-\.]*'
    # NAMESPACE_FORMAT_REGEX_JS = PATH_REGEX_STR + '[a-zA-Z0-9_\-]|[a-zA-Z0-9_]'
    PATH_REGEX_STR = '[a-zA-Z0-9_\-\.]+'

    # NO_SUFFIX_REGEX = /(?<!\.git|\.atom)/.freeze
    # NAMESPACE_FORMAT_REGEX = /(?:#{NAMESPACE_FORMAT_REGEX_JS})#{NO_SUFFIX_REGEX}/.freeze
    # REPO_PATH_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})#{NO_SUFFIX_REGEX}/.freeze
    NAMESPACE_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze
    REPO_PATH_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze
    # FULL_NAMESPACE_FORMAT_REGEX = %r{(#{NAMESPACE_FORMAT_REGEX}/){,#{::Namespace::NUMBER_OF_ANCESTORS_ALLOWED}}#{NAMESPACE_FORMAT_REGEX}}.freeze

    def root_namespace_route_regex
      @root_namespace_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(TOP_LEVEL_ROUTES).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          (?!(#{illegal_words})/)
          #{NAMESPACE_FORMAT_REGEX}
        }x
      end
    end

    def full_namespace_route_regex
      @full_namespace_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          #{root_namespace_route_regex}
          (?:
            /
            (?!#{illegal_words}/)
            #{NAMESPACE_FORMAT_REGEX}
          ){,#{Namespace.number_of_ancestors_allowed}}
        }x
      end
    end

    def repo_route_regex
      @repo_route_regex ||= begin
        illegal_words = Regexp.new(Regexp.union(ILLEGAL_REPO_PATH_WORDS).source, Regexp::IGNORECASE)

        single_line_regexp %r{
          (?!(#{illegal_words})/)
          #{REPO_PATH_FORMAT_REGEX}
        }x
      end
    end

    def base_full_repo_regex(separator)
      illegal_words = Regexp.new(Regexp.union(ILLEGAL_GROUP_PATH_WORDS).source, Regexp::IGNORECASE)

      single_line_regexp %r{
        #{root_namespace_route_regex}
        (
          (?:
            #{separator}
            #{REPO_PATH_FORMAT_REGEX}
          )
          |
          (?:
            #{separator}
            (?!#{illegal_words}/)
            #{NAMESPACE_FORMAT_REGEX}
          ){1,#{Namespace.number_of_ancestors_allowed}}
          (?:
            #{separator}
            (#{repo_route_regex})
          )
        )
      }x
    end

    def full_repo_route_regex
      # @full_repo_route_regex ||= single_line_regexp %r{#{full_namespace_route_regex}/#{repo_route_regex}}
      @full_repo_route_regex ||= base_full_repo_regex('/')
    end

    def encode_full_repo_route_regex
      @encode_full_repo_route_regex ||= single_line_regexp(%r{\d+|#{base_full_repo_regex('%2F')}}x)
    end

    def repository_route_regex
      @repository_route_regex ||= /(#{full_namespace_route_regex}|#{personal_snippet_repository_path_regex})\.*/.freeze
    end

    def repository_git_route_regex
      @repository_git_route_regex ||= /#{repository_route_regex}\.git/.freeze
    end

    def repository_wiki_git_route_regex
      @repository_wiki_git_route_regex ||= /#{full_namespace_route_regex}\.*\.wiki\.git/.freeze
    end

    def full_namespace_path_regex
      @full_namespace_path_regex ||= %r{\A#{full_namespace_route_regex}/\z}
    end

    def full_repo_path_regex
      # @full_repo_path_regex ||= %r{\A#{full_namespace_route_regex}/#{repo_route_regex}/\z}
      @full_repo_path_regex ||= %r{\A#{full_repo_route_regex}/\z}
    end

    def full_repo_git_path_regex
      @full_repo_git_path_regex ||= %r{\A\/?(?<namespace_path>#{full_namespace_route_regex})\/(?<repo_path>#{repo_route_regex})\.git\z}
    end

    def namespace_format_regex
      @namespace_format_regex ||= /\A#{NAMESPACE_FORMAT_REGEX}\z/.freeze
    end

    def namespace_format_message
      "can contain only letters, digits, '_', '-' and '.'. " \
      "Cannot start with '-' or end in '.', '.git' or '.atom'." \
    end

    def repo_path_format_regex
      @repo_path_format_regex ||= /\A#{REPO_PATH_FORMAT_REGEX}\z/.freeze
    end

    def repo_path_format_message
      "can contain only letters, digits, '_', '-' and '.'. " \
      "Cannot start with '-', end in '.git' or end in '.atom'" \
    end

    def archive_formats_regex
      #                           |zip|tar|    tar.gz    |         tar.bz2         |
      @archive_formats_regex ||= /(zip|tar|tar\.gz|tgz|gz|tar\.bz2|tbz|tbz2|tb2|bz2)/.freeze
    end

    def git_reference_regex
      # Valid git ref regex, see:
      # https://www.kernel.org/pub/software/scm/git/docs/git-check-ref-format.html

      @git_reference_regex ||= single_line_regexp %r{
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

    private

    def personal_snippet_path_regex
      /snippets/
    end

    def personal_snippet_repository_path_regex
      %r{#{personal_snippet_path_regex}/\d+}
    end

    def single_line_regexp(regex)
      # Turns a multiline extended regexp into a single line one,
      # because `rake routes` breaks on multiline regexes.
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end
  end
end
