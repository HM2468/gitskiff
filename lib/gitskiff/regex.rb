# frozen_string_literal: true

require_relative 'path_regex'

module Gitskiff
  module Regex
    extend self

    def matchCountriesText
      'Ѐ-ӿ一-龥'
    end

    def group_complete_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)([^.])+\s*[-a-zA-Z0-9_.()（）#{matchCountriesText}＀-￿+]+\z/.freeze
    end

    def group_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!.*\/.*)^(?!\s.*)([^.])+\s*[-a-zA-Z0-9_.()（）#{matchCountriesText}＀-￿+]+\z/.freeze
    end
    alias user_name_regex group_name_regex

    def user_id_regex
      @user_id_regex ||= Regexp.new(Gitskiff::PathRegex::PATH_REGEX_STR).freeze
    end
    alias api_username_regex user_id_regex
    alias api_reponame_regex user_id_regex

    def username_regex
      @username_regex ||= /\A#{Gitskiff::Regex.user_id_regex.source}\z/.freeze
    end

    def codeowner_username_regex
      @codeowner_username_regex ||= /^@#{Gitskiff::Regex.user_id_regex.source}\z/.freeze
    end

    def repo_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!\+)[-a-zA-Z0-9_.#{matchCountriesText}＀-￿+ ]+\z/.freeze
    end

    def path_regex
      /\A[a-zA-Z.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def repo_path_regex
      /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def pages_domain_regex
      /(.+\.)?gitskiff\.io\z/.freeze
    end

    def blob_path_regex
      /[^\0]+/
    end

    def front_path_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)[a-zA-Z.][a-zA-Z0-9_\-]*\z/.freeze
    end

    def hosts_regx
      /^https?:\/\/(#{Settings.gitskiff['hosts'].join("|")})\//.freeze
    end

    def http_url_ip_regex
      /(^$)|(^(http|https):\/\/(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5]).*)|(^(http|https):\/\/[a-zA-Z0-9]+([_\-\.]{1}[a-zA-Z0-9]+)*\.[a-zA-Z]{2,10}(:[0-9]{1,10})?(\?.*)?(\/.*)?$)/.freeze
    end

    def label_name_regex
      /\A[-a-zA-Z0-9\/\\_.#{matchCountriesText}‐-‟　-〟＀-￯]{2,20}\z/.freeze
    end

    def label_color_regex
      /\A[0-9a-fA-F]{6}|#[0-9a-fA-F]{3}\z/.freeze
    end

    def email_regex
      /\A[\w+\-.]+@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i.freeze
    end

    def contribution_raw_regx
      /pid:(?<p_id>\d+).+:action:(?<action>\d+):(?<target_type>Ticket|PullRequest|Commit):(?<target_id>[^:\s]+)(:ref:(?<ref>[^:\s]+))?/i
    end

    def contribution_statistic_team_regx(commit_id)
      /pid:\d+:[\w]+:action:\d+:commit:#{commit_id}(:ref:[^,:\s]+)?(:eid:(?<eid>[\d&]+))?/
    end

    def releases_tags_version_reg
      /\A(?=.{1,191}$)/.freeze
    end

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

    def ssh_sha256_fingerprint_regex
      %r{\A(SHA256:)?(?<sha256_fingerprint>[A-Za-z0-9+/]{43})\Z}.freeze
    end

    def breakline_regex
      @breakline_regex ||= /\r\n|\r|\n/
    end

    def filter_ansi_color_regex
      /\x1B\[(([0-9]{1,2})?(;)?([0-9]{1,2})?)?[m,K,H,f,J]/.freeze
    end

    def team_namespace_repo_path
      /[a-zA-Z.0-9_\-]+((%2F)[a-zA-Z.+0-9_\-]+)+|\d+/
    end

    def only_number_regex
      /\A\d+\z/.freeze
    end

    def template_file_suffix
      /\.(yaml|md|yml)$/
    end

    private

    def single_line_regexp(regex)
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end
  end
end
