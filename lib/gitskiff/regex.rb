module Gitskiff
  module Regex
    extend self

    def matchCountriesText
      '\u0400-\u04FF\u4e00-\u9fa5'
      # '\u4e00-\u9fa5'
    end

    def group_complete_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)([^.])+\s*[-a-zA-Z0-9_.()（）#{matchCountriesText}\uff00-\uffff+]+\z/.freeze
    end

    def diff_note
      /diff_note_\d+/i.freeze
    end

    def note
      /note_(\d+)/.freeze
    end

    def group_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!.*\/.*)^(?!\s.*)([^.])+\s*[-a-zA-Z0-9_.()（）#{matchCountriesText}\uff00-\uffff+]+\z/.freeze
    end
    alias user_name_regex group_name_regex

    def team_name_regex
      /[a-zA-Z0-9_\-#{matchCountriesText}]\p{L}*\z/.freeze
    end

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
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!\+)[-a-zA-Z0-9_.#{matchCountriesText}\uff00-\uffff+ ]+\z/.freeze
    end

    def repo_label_name_regex
      /\A[0-9A-Za-z#{matchCountriesText}]{1}[A-Za-z0-9\-#{matchCountriesText}]{0,34}\z/.freeze
    end

    def path_regex
      /\A[a-zA-Z.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def repo_path_regex
      /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def api_path_regex
      /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def wiki_path_regex
      /\A[a-zA-Z\u0400-\u04FF0-9.][a-zA-Z\u0400-\u04FF0-9_\-.]{1,190}\z/.freeze
      # /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/.freeze
    end

    def invite_code_regex
      /\A[a-zA-Z0-9_\-]+\z/.freeze
    end

    def identity_verify
      /^([1-6][1-9]|50)\d{4}(18|19|20)\d{2}((0[1-9])|10|11|12)(([0-2][1-9])|10|20|30|31)\d{3}[0-9Xx]$|^((\s?[A-Za-z])|([A-Za-z]{2}))\d{6}((\([0-9aA]\))|(\([0-9aA]\)))$|^[1|5|7][0-9]{6}\([0-9Aa]\)|^[a-zA-Z][0-9]{9}$|^([HM](\d{6}|\d{10})(\(\w{1}\))?)$|^\d{8}$|^[a-zA-Z0-9]{10}$|^\d{18}$/.freeze
    end

    def pages_domain_regex
      /(.+\.)?(gitskiff|gitskiff)\.io\z/.freeze
    end

    def blob_path_regex
      /[^\0]+/
    end

    def disk_path_regex
      /[^\0]+/
    end

    def front_path_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)[a-zA-Z.][a-zA-Z0-9_\-]*\z/.freeze
    end

    def hosts_regx
      /^https?:\/\/(#{Settings.gitskiff['hosts'].join("|")})\//.freeze
    end

    def git_protocol
      /^git:\/\//.freeze
    end

    def http_url_ip_regex
      /(^$)|(^(http|https):\/\/(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5]).*)|(^(http|https):\/\/[a-zA-Z0-9]+([_\-\.]{1}[a-zA-Z0-9]+)*\.[a-zA-Z]{2,10}(:[0-9]{1,10})?(\?.*)?(\/.*)?$)/.freeze
    end

    def label_name_regex
      /\A[-a-zA-Z0-9\/\\_.#{matchCountriesText}\u2010-\u201f\u3000-\u301f\uff00-\uffef]{2,20}\z/.freeze
    end

    def label_color_regex
      /\A[0-9a-fA-F]{6}|#[0-9a-fA-F]{3}\z/.freeze
    end

    def email_regex
      /\A[\w+\-.]+@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i.freeze
    end

    def email_suffix_regex
      /\A@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i.freeze
    end

    def repo_id_regex
      /[a-zA-Z.0-9_\-]+\/[a-zA-Z.0-9_\-]+/
    end

    def password_regx
      /^(?=.*[0-9])(?=.*[a-zA-Z!@_#$%^&*()\-+=,.?]).{6,32}$/.freeze
    end

    def block_email_regx
      /^((youmn)|(daishiaa)|(shuengfeng)|(shuyuasd)|(mnbvcc)|(yuancun)|(joboto)|(kose19)|(denggeng)|(shahabao)|(wuhabao)|(xiaoguaizi)|(wotongcai)|(hb22)|(vttr56)|(nwe2)|(youmng)|(ghg)|(hb110)|(ha22)|(hc110)|(fcfcw)|(lsbdjx)|(javdp)|(dxc800)|(dggh)|(aawww)|(rttr)|(fggkk)|(csqian)|(xuweih)|(zxccxzs)|(ytryhrtyh))([0-9])+@(163|126|outlook)(\.com)/
    end

    def contribution_raw_regx
      /pid:(?<p_id>\d+).+:action:(?<action>\d+):(?<target_type>Ticket|PullRequest|Commit|Milestone):(?<target_id>[^:\s]+)(:ref:(?<ref>[^:\s]+))?/i
    end

    def contribution_statistic_team_regx(commit_id)
      /pid:\d+:[\w]+:action:\d+:commit:#{commit_id}(:ref:[^,:\s]+)?(:eid:(?<eid>[\d&]+))?/
    end

    def releases_tags_version_reg
      /\A(?=.{1,191}$)/.freeze
    end

    def change_ticket_state_event_regex
      /(system:(?<system>\S+)\|)?(?<icon>icon-[^|]+)\|(?<color>#[a-zA-Z0-9]+)\|(?<title>.+$)/.freeze
    end

    def ban_import_hosts
      hosts = Settings.gitskiff.hosts.join('|')
      /^(https?:\/\/|)(www.|)(#{hosts})\/.+/i.freeze
    end

    def download_tools
      /curl|Wget|HOMEBREW|npm|node|Composer/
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

    def archive_formats_regex
      #                           |zip|tar.gz |
      @archive_formats_regex ||= /(zip|tar\.gz)/.freeze
    end

    def single_line_regexp(regex)
      # Turns a multiline extended regexp into a single line one,
      # because `rake routes` breaks on multiline regexes.
      Regexp.new(regex.source.gsub(/\(\?#.+?\)/, '').gsub(/\s*/, ''), regex.options ^ Regexp::EXTENDED).freeze
    end

    def ticket_state_command_regex
      /[a-zA-Z_]/.freeze
    end

    def ssh_sha256_fingerprint_regex
      %r{\A(SHA256:)?(?<sha256_fingerprint>[A-Za-z0-9+/]{43})\Z}.freeze
    end

    def date_regex
      /^((((19|20)\d{2})-(0?[13-9]|1[012])-(0?[1-9]|[12]\d|30))|(((19|20)\d{2})-(0?[13578]|1[02])-31)|(((19|20)\d{2})-0?2-(0?[1-9]|1\d|2[0-8]))|((((19|20)([13579][26]|[2468][048]|0[48]))|(2000))-0?2-29))$/.freeze
    end

    def time_regex
      /([0-1][0-9]|[2][0-3]):[0-5][0-9]:[0-5][0-9]/
    end

    def url_regex
      /\A(http:\/\/|https:\/\/)?((([a-zA-Z0-9#{matchCountriesText}]|[a-zA-Z0-9#{matchCountriesText}][-a-zA-Z0-9#{matchCountriesText}]*[a-zA-Z0-9#{matchCountriesText}])\.)+([A-Za-z0-9]|[A-Za-z0-9][A-Za-z0-9-]*[A-Za-z0-9]))?(\/.*)?\z/.freeze
    end

    def personal_weibo_regex
      /^https?:\/\/weibo.com\/.+/
    end

    # Strict URL for user-submitted social profile links.
    # Requires https:// (or http://), a valid hostname and optional path/query.
    def social_url_regex
      %r{\Ahttps?://[a-zA-Z0-9\-]+(\.[a-zA-Z0-9\-]+)+(/[^\s]*)?\z}.freeze
    end

    def yml_name_regex
      /\A[^\s|\/|\.]+(?!=\/)\.yml\z/
    end

    def team_namespace_repo_path
      /[a-zA-Z.0-9_\-]+((%2F)[a-zA-Z.+0-9_\-]+)+|\d+/
    end

    def only_number_regex
      /\A\d+\z/.freeze
    end

    def open_api_git_tree_url_regex
      /\/api\/v5\/repos\/#{api_username_regex}\/#{api_reponame_regex}\/git\/trees\/.+/
    end

    def md5_regex
      /\A[a-fA-F0-9]{32}\z/i.freeze
    end

    def github_pat_regex
      /\A[A-Za-z0-9_]{1,255}\z/.freeze
    end

    def credential_uid_regex
      /\A[A-Za-z0-9\\-]{1,36}\z/.freeze
    end

    def breakline_regex
      @breakline_regex ||= /\r\n|\r|\n/
    end

    def filter_ansi_color_regex
      /\x1B\[(([0-9]{1,2})?(;)?([0-9]{1,2})?)?[m,K,H,f,J]/.freeze
    end

    def repo_tag_archive_filename
      /(?!\/|.*(?:[\/.]\.|\/\/|@\{|\\))[^\000-\040\177~^:?*\[]+(?<!\.lock)(?<![\/.])+(.zip|.tar.gz)/.freeze
    end

    def ip_address
      /^((2(5[0-5]|[0-4]\d))|[0-1]?\d{1,2})(\.((2(5[0-5]|[0-4]\d))|[0-1]?\d{1,2})){3}$/
    end

    def github_repo_url
      /^https:\/\/github\.com\/([\w.-]+)\/([\w.-]+)(\.git)?$/
    end

    def template_file_suffix
      /\.(yaml|md|yml)$/
    end

    private

    def to_javascript(regexp)
      str = regexp.inspect.
            sub('\\A', '^').
            sub('\\Z', '$').
            sub('\\z', '$').
            sub(/^\//, '').
            sub(/\/[a-z]*$/, '').
            gsub(/\(\?#.+\)/, '').
            gsub(/\(\?-\w+:/, '(')
      Regexp.new(str).source
    end

    JS_METHOD_SUFFIX = %r{\A(.*)_to_js\Z}

    # *_to_js
    def method_missing(m, *args, &block)
      if JS_METHOD_SUFFIX.match(m)
        result = self.send($1, *args, &block)
        to_javascript(result)
      else
        super
      end
    end
  end
end
