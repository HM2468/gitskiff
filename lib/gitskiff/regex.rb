# frozen_string_literal: true

require_relative 'path_regex'

module Gitskiff
  module Regex
    extend self
    extend PathRegex

    # Cyrillic (U+0400–U+04FF) + CJK Unified Ideographs (U+4E00–U+9FA5)
    UNICODE_NAME_CHARS = 'Ѐ-ӿ一-龥'

    # Patterns several places must agree on. A single-use or trivial regex
    # stays inline where it is used, or as a constant of the class that owns
    # it — it does not belong here.

    # Git object ids: a SHA-1 commit id, or a SHA-1 / SHA-256 object id
    SHA1_OID = /\A[0-9a-f]{40}\z/
    GIT_OID  = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/
    # A '#RRGGBB' color (ticket type / state / priority colors)
    HEX_RGB_COLOR = /\A#[0-9a-fA-F]{6}\z/
    # Quoted object names in flash messages, rendered bold italic. The same
    # source is used by app/javascript/flash.js (test/unit/regex_test.rb).
    FLASH_QUOTED_OBJECT = /"([^"\n]+)"|(?<![\p{L}\p{N}_])'([^\n]+?)'(?![\p{L}\p{N}_])|“([^”\n]+)”|‘([^’\n]+)’|「([^」\n]+)」|『([^』\n]+)』/
    # Chinese, Japanese or Korean script: such search queries fall back to
    # substring matching (JavaScript spells it \p{Script=Han} … in
    # kb_tree_controller.js)
    CJK_SCRIPT_CHARACTER = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/
    # Ticket idents: "<key>-<number>" (ISSUE-12). The key is the ticket
    # type's ident_key — a letter, then 1–4 letters or digits (2–5
    # characters) — the number the ticket's ident_iid. One definition for
    # the models (Ident, TicketType), Markdown references, commit message
    # parsing, comment linking and search; a site anchors it and names its
    # capture groups.
    TICKET_IDENT_KEY = '[A-Z][A-Z0-9]{1,4}'
    TICKET_IDENT     = /#{TICKET_IDENT_KEY}-\d+/
    # The key alone, and the ident with its two parts captured, as whole strings
    TICKET_IDENT_KEY_PATTERN = /\A#{TICKET_IDENT_KEY}\z/
    TICKET_IDENT_PATTERN     = /\A(?<key>#{TICKET_IDENT_KEY})-(?<number>\d+)\z/
    # Search box entries naming tickets rather than words. Search::Query
    # classifies with TICKET_IDENT_QUERY: a number ("#12") or a key with a
    # number, any case and with or without "#". Ticket.fuzzy_search matches
    # the upper-cased text with TICKET_IDENT_PREFIX: a key — a prefix of a
    # longer one included, "ISS" matches ISSUE — with an optional number
    # prefix ("ISSUE-1" also matches ISSUE-10 … ISSUE-19, ISSUE-100 …).
    TICKET_IDENT_QUERY  = /\A(?:#\d+|#?[A-Za-z][\w]*-\d+)\z/
    TICKET_IDENT_PREFIX = /\A(?<key>[A-Z][A-Z0-9]{0,4})(?:-(?<number>\d*))?\z/
    # A bare ident in prose is a ticket reference ("see ISSUE-12"): not glued
    # to a word, path, entity or dash before it ("fix-ISSUE-12" is a branch
    # name, "#ISSUE-12" an entity), nor to a word char or dash after it
    # ("ISSUE-12abc" a word). Callers compose the two ends around their own
    # capture group; TICKET_IDENT_REFERENCE is the whole thing for scanning.
    TICKET_IDENT_REF_BEFORE = '(?<![\p{Word}@.\/#!&:\-])'
    TICKET_IDENT_REF_AFTER  = '(?![\p{Word}\-])'
    TICKET_IDENT_REFERENCE  = /#{TICKET_IDENT_REF_BEFORE}#{TICKET_IDENT}#{TICKET_IDENT_REF_AFTER}/

    def namespace_complete_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/.freeze
    end

    def namespace_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!.*\/.*)^(?!\s.*)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/.freeze
    end

    def repo_name_regex
      /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!\+)[-a-zA-Z0-9_.#{UNICODE_NAME_CHARS}＀-￿+ ]+\z/.freeze
    end

    # Network / URL

    def pages_domain_regex
      /(.+\.)?gitskiff\.io\z/.freeze
    end

    def hosts_regx
      /^https?:\/\/(#{Settings.gitskiff['hosts'].map { |h| Regexp.escape(h) }.join('|')})\//.freeze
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

    # Miscellaneous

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
