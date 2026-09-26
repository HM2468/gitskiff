# frozen_string_literal: true

module Gitskiff
  module PathRegex
    extend self

    # Reserved path constants

    TOP_LEVEL_ROUTES = %w[-].freeze

    # Top-level routes in active use — cannot be used as a namespace/username
    REGISTERED_TOP_LEVEL_ROUTES = %w[
      admin
      api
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
      wiki
    ].freeze

    # Reserved sub-paths under /:namespace/
    GROUP_ROUTES = %w[- dashboard home settings].freeze

    ILLEGAL_REPO_PATH_WORDS    = REPO_WILDCARD_ROUTES
    ILLEGAL_REPO_PATH_SUFFIXES = %w[.git .wiki .code .team].freeze
    ILLEGAL_GROUP_PATH_WORDS   = (REPO_WILDCARD_ROUTES | GROUP_ROUTES).freeze

    # Words that cannot be used as a namespace or username
    RESERVED_NAMESPACE_PATHS = (TOP_LEVEL_ROUTES | REGISTERED_TOP_LEVEL_ROUTES).freeze

    # Format constants

    PATH_REGEX_STR         = '[a-zA-Z0-9_\-\.]+'
    NAMESPACE_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze
    REPO_PATH_FORMAT_REGEX = /(?:#{PATH_REGEX_STR})/.freeze

    # Namespace / repo route regexes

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
      "Cannot start with '-' or end in '.', '.git' or '.atom'."
    end

    def repo_path_format_regex
      @repo_path_format_regex ||= /\A#{REPO_PATH_FORMAT_REGEX}\z/.freeze
    end

    def repo_path_format_message
      "can contain only letters, digits, '_', '-' and '.'. " \
      "Cannot start with '-', end in '.git' or end in '.atom'"
    end

    def archive_formats_regex
      @archive_formats_regex ||= /(zip|tar|tar\.gz|tgz|gz|tar\.bz2|tbz|tbz2|tb2|bz2)/.freeze
    end

    # Path format regexes

    def path_regex
      /\A[a-zA-Z.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def repo_path_regex
      /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def front_path_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)[a-zA-Z.][a-zA-Z0-9_\-]*\z/.freeze
    end

    def blob_path_regex
      /[^\0]+/
    end

    def user_id_regex
      @user_id_regex ||= Regexp.new(PATH_REGEX_STR).freeze
    end
    alias api_username_regex user_id_regex
    alias api_reponame_regex user_id_regex

    def username_regex
      @username_regex ||= /\A#{user_id_regex.source}\z/.freeze
    end

    def codeowner_username_regex
      @codeowner_username_regex ||= /^@#{user_id_regex.source}\z/.freeze
    end

    def team_namespace_repo_path
      /[a-zA-Z.0-9_\-]+((%2F)[a-zA-Z.+0-9_\-]+)+|\d+/
    end

    # Git ref

    def git_reference_regex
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
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end
  end
end
