# frozen_string_literal: true

require_relative 'path_regex'

module Gitskiff
  module Regex
    extend self
    # 引入 PathRegex 所有方法，使 Gitskiff::Regex.path_regex 等调用继续有效
    include PathRegex

    # 名称展示格式

    # Cyrillic (U+0400–U+04FF) + CJK Unified Ideographs (U+4E00–U+9FA5)
    UNICODE_NAME_CHARS = 'Ѐ-ӿ一-龥'

    def namespace_complete_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/.freeze
    end

    def namespace_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!.*\/.*)^(?!\s.*)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/.freeze
    end

    def repo_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!\+)[-a-zA-Z0-9_.#{UNICODE_NAME_CHARS}＀-￿+ ]+\z/.freeze
    end

    # 网络 / URL

    def pages_domain_regex
      /(.+\.)?gitskiff\.io\z/.freeze
    end

    def hosts_regx
      /^https?:\/\/(#{Settings.gitskiff['hosts'].join("|")})\//.freeze
    end

    def http_url_ip_regex
      /(^$)|(^(http|https):\/\/(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5]).*)|(^(http|https):\/\/[a-zA-Z0-9]+([_\-\.]{1}[a-zA-Z0-9]+)*\.[a-zA-Z]{2,10}(:[0-9]{1,10})?(\?.*)?(\/.*)?$)/.freeze
    end

    def email_regex
      /\A[\w+\-.]+@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i.freeze
    end

    # SSH

    def ssh_sha256_fingerprint_regex
      %r{\A(SHA256:)?(?<sha256_fingerprint>[A-Za-z0-9+/]{43})\Z}.freeze
    end

    # Label

    def label_name_regex
      /\A[-a-zA-Z0-9\/\\_.#{UNICODE_NAME_CHARS}‐-‟　-〟＀-￯]{2,20}\z/.freeze
    end

    def label_color_regex
      /\A[0-9a-fA-F]{6}|#[0-9a-fA-F]{3}\z/.freeze
    end

    # Contribution / 统计

    def contribution_raw_regx
      /pid:(?<p_id>\d+).+:action:(?<action>\d+):(?<target_type>Ticket|PullRequest|Commit):(?<target_id>[^:\s]+)(:ref:(?<ref>[^:\s]+))?/i
    end

    def contribution_statistic_team_regx(commit_id)
      /pid:\d+:[\w]+:action:\d+:commit:#{commit_id}(:ref:[^,:\s]+)?(:eid:(?<eid>[\d&]+))?/
    end

    # 其他

    def releases_tags_version_reg
      /\A(?=.{1,191}$)/.freeze
    end

    def breakline_regex
      @breakline_regex ||= /\r\n|\r|\n/
    end

    def filter_ansi_color_regex
      /\x1B\[(([0-9]{1,2})?(;)?([0-9]{1,2})?)?[m,K,H,f,J]/.freeze
    end

    def only_number_regex
      /\A\d+\z/.freeze
    end

    def template_file_suffix
      /\.(yaml|md|yml)$/
    end
  end
end
