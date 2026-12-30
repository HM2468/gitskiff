# frozen_string_literal: true

module Gitskiff
  module Regex
    # Cyrillic (U+0400–U+04FF) + CJK Unified Ideographs (U+4E00–U+9FA5)
    UNICODE_NAME_CHARS = 'Ѐ-ӿ一-龥'

    # Every non-trivial format pattern of the application lives here, always
    # as a constant named after what it matches, without a _REGEX suffix. A trivial one-off (/\.git\z/, /[\s,]+/) stays inline where it
    # is used; so do patterns matching internal names or third-party message
    # text, and those of the GitLab-derived Git layer (docs/coding_rules/general.md §G3).

    # Git object ids: a SHA-1 commit id, or a SHA-1 / SHA-256 object id
    SHA1_OID = /\A[0-9a-f]{40}\z/
    GIT_OID  = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/
    # A lowercase SHA-256 hex digest: LFS object ids, check-run callback token digests
    SHA256_HEX = /\A[0-9a-f]{64}\z/
    # A '#RRGGBB' color (ticket type / state / priority colors)
    HEX_RGB_COLOR = /\A#[0-9a-fA-F]{6}\z/
    # Quoted object names in flash messages, rendered bold italic. The same
    # source is used by app/javascript/flash.js (test/lib/gitskiff/regex_test.rb).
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
    # Ticket search box entries naming one ticket rather than words
    # (Search::Query's :ident mode, Ticket.where_team_ident): a full ident
    # in any case, with or without "#" ("ISSUE-12", "issue-12", "#ISSUE-12").
    # A number alone names no ticket — it is unique only within a type — so
    # anything else ("#12", "12", "ISSUE", "ISSUE-", "ABCDEFG-1") is
    # searched as text. Ticket pickers match as the user
    # types instead: Ticket.fuzzy_search matches the upper-cased text with
    # TICKET_IDENT_PREFIX — a key, a prefix of a longer one included ("ISS"
    # matches ISSUE), with an optional number prefix ("ISSUE-1" also matches
    # ISSUE-10 … ISSUE-19, ISSUE-100 …).
    TICKET_IDENT_QUERY  = /\A#?#{TICKET_IDENT_KEY}-\d+\z/i
    TICKET_IDENT_PREFIX = /\A(?<key>[A-Z][A-Z0-9]{0,4})(?:-(?<number>\d*))?\z/
    # A bare ident in prose is a ticket reference ("see ISSUE-12"): not glued
    # to a word, path, entity or dash before it ("fix-ISSUE-12" is a branch
    # name, "#ISSUE-12" an entity), nor to a word char or dash after it
    # ("ISSUE-12abc" a word). Callers compose the two ends around their own
    # capture group; TICKET_IDENT_REFERENCE is the whole thing for scanning.
    TICKET_IDENT_REF_BEFORE = '(?<![\p{Word}@.\/#!&:\-])'
    TICKET_IDENT_REF_AFTER  = '(?![\p{Word}\-])'
    TICKET_IDENT_REFERENCE  = /#{TICKET_IDENT_REF_BEFORE}#{TICKET_IDENT}#{TICKET_IDENT_REF_AFTER}/
    # A priority filter value of the team ticket lists, "<ticket_priority_set_id>:<level>"
    # (Teams::DashboardService#ticket_priorities builds it, Tickets::DashboardListService reads it)
    TICKET_PRIORITY_FILTER = /\A(?<set_id>\d+):(?<level>\d+)\z/

    # Commit message commands (Gitskiff::TicketExtractor): an optional command
    # word, the ticket references it applies to, and an optional
    # "state to <title>" tail ("close ISSUE-12 BUG-3", "ISSUE-4 状态变为 Done").
    # A reference is the bare ident or the ident closing a ticket URL
    # (…/tickets/ISSUE-12, …/tickets?id=ISSUE-12). The state titles are the
    # team's, so the extractor composes the full pattern from these sources
    # at run time.
    COMMIT_LINK_COMMAND   = '[Ll]ink(?:ed|ing)?|[Rr]elat(?:e[d]?|ing)'
    COMMIT_CLOSE_COMMAND  = '[Cc]los(?:e[sd]?|ing)|[Ff]ix(?:e[sd]|ing)?|[Rr]esolv(?:e[sd]?|ing)'
    COMMIT_REPLY_COMMAND  = '[Cc]omment|[Rr]eply'
    COMMIT_TICKET_COMMAND = "(?<command>#{COMMIT_LINK_COMMAND}|#{COMMIT_CLOSE_COMMAND}|#{COMMIT_REPLY_COMMAND})"
    # Between a command and its references: whitespace only ("close ISSUE-12")
    COMMIT_COMMAND_GAP    = '\s*'
    TICKET_URL_PREFIX     = '[a-zA-Z]+:\/\/[0-9a-zA-Z_\.\:]+(\/[0-9a-zA-Z_\-\/]+){1,7}(\/tickets)*(\?\S*(id|ticket_id|ticket)\=|\/)'
    COMMIT_TICKET_REF     = "(?:#{TICKET_URL_PREFIX}|#{TICKET_IDENT_REF_BEFORE})(?<ident>#{TICKET_IDENT.source})#{TICKET_IDENT_REF_AFTER}"
    COMMIT_TICKET_REFS    = "(?<idents>((#{COMMIT_TICKET_REF})\\s*)+)"
    COMMIT_STATE_TO       = '(?<state_to>state(\s+|_|-)to|(状态)?(变|更改|修改|变更|更新)(为)?)'
    # One reference (captures :ident), and a link / relate command with its references
    COMMIT_TICKET_REFERENCE = Regexp.new(COMMIT_TICKET_REF)
    COMMIT_LINK_TICKETS     = Regexp.new("#{COMMIT_LINK_COMMAND}#{COMMIT_COMMAND_GAP}#{COMMIT_TICKET_REFS}")
    # A commit message opening with a ticket ident in brackets ("[ISSUE-12]
    # Fix the login redirect"): the ticket a push links the commit to when
    # the repository's commit_ticket_link_enabled switch is on
    COMMIT_TICKET_PREFIX = /\A\[(?<ident>#{TICKET_IDENT_KEY}-\d+)\]/
    # "re !3", "comment !3, !4 and !5" (Gitskiff::PullRequestExtractor)
    COMMIT_PULL_REQUEST_COMMENT = /((?:[Rr][Ee]|[Cc]omment) +(?:(?:pullrequst? +)?!\d+(?:(?:, *| +and +)?))+)/

    # Markdown

    # References in prose (Markdown::References): @user, ISSUE-12 (a ticket
    # by ident), !3 (a pull request), commit:1a2b3c4
    MARKDOWN_REFERENCE = /
      (?<![\p{Word}@.\/#!&:])                       # not glued to a word, path or entity
      (?:
        @(?<user>\p{Word}(?:[\p{Word}.\-]*\p{Word})?)
        |#{TICKET_IDENT_REF_BEFORE}(?<ticket>#{TICKET_IDENT})#{TICKET_IDENT_REF_AFTER}
        |!(?<pull>\d+)
        |commit:(?<commit>\h{7,40})
      )
      (?![\p{Word}])
    /x
    # A YAML front matter block opening the document
    MARKDOWN_FRONT_MATTER = /\A---[ \t]*\n(?<yaml>.*?)\n---[ \t]*(?:\n|\z)/m
    # A bare URL to autolink; trailing punctuation belongs to the sentence
    MARKDOWN_AUTOLINK_URL = /https?:\/\/[^\s<>"'`]+(?<![.,;:!?)\]}])/
    # Footnote ids the sanitizer keeps; headings may carry any id
    MARKDOWN_FOOTNOTE_ID  = /\Afn(?:ref)?-[\w-]+\z/
    # The block marker opening a line: heading, quote, bullet or ordered item
    MARKDOWN_LINE_MARKER  = /\A\s*(?:[#>]+|[-*+]|\d+[.)])\s+/

    # Paths (reserved words and suffixes: Gitskiff::PathRules)

    # One namespace or repo path segment
    PATH_SEGMENT = '[a-zA-Z0-9_\-\.]+'

    NAMESPACE_PATH = /\A[a-zA-Z.][a-zA-Z0-9_\-.]{1,190}\z/
    REPO_PATH      = /\A[a-zA-Z0-9.][a-zA-Z0-9_\-.]{1,190}\z/
    # The stricter rule for a new or renamed namespace path
    FRONT_PATH     = /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)[a-zA-Z.][a-zA-Z0-9_\-]*\z/
    # A file path inside a repository
    BLOB_PATH      = /[^\0]+/

    USERNAME           = /\A#{PATH_SEGMENT}\z/
    CODEOWNER_USERNAME = /^@#{PATH_SEGMENT}\z/

    # Git

    # A ref name by the rules of git-check-ref-format, unanchored; the numbers
    # below are those rules (GitObject::RefValidator)
    GIT_REFERENCE = /
      (?!
         \/|          # 6: does not begin with a slash
         .*(?:        # does not contain
            [\/.]\.|  # 1, 3
            \/\/|     # 6
            @\{|      # 8
            \\        # 9
         )
      )
      [^\000-\040\177~^:?*\[]+  # 4, 5
      (?<!\.lock)               # 1: does not end with .lock
      (?<![\/.])                # 6, 7: does not end with a slash or a dot
    /x

    # Names

    NAMESPACE_COMPLETE_NAME = /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/
    NAMESPACE_NAME = /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!.*\/.*)^(?!\s.*)([^.])+\s*[-a-zA-Z0-9_.()（）#{UNICODE_NAME_CHARS}＀-￿+]+\z/
    REPO_NAME      = /\A(?!_)(?!.*?_$)(?!-)(?!.*-$)(?!\+)[-a-zA-Z0-9_.#{UNICODE_NAME_CHARS}＀-￿+ ]+\z/

    # Network / URL

    # Empty, or an http(s) URL on an IPv4 address or a domain name
    HTTP_URL = /(^$)|(^(http|https):\/\/(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5]).*)|(^(http|https):\/\/[a-zA-Z0-9]+([_\-\.]{1}[a-zA-Z0-9]+)*\.[a-zA-Z]{2,10}(:[0-9]{1,10})?(\?.*)?(\/.*)?$)/
    EMAIL    = /\A[\w+\-.]+@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i

    # SSH

    SSH_SHA256_FINGERPRINT = %r{\A(SHA256:)?(?<sha256_fingerprint>[A-Za-z0-9+/]{43})\Z}

    # Label

    LABEL_NAME  = /\A[-a-zA-Z0-9\/\\_.#{UNICODE_NAME_CHARS}‐-‟　-〟＀-￯]{2,20}\z/
    # A label color as stored: the bare 6-digit hex (Teams::LabelsController strips the "#")
    LABEL_COLOR = /\A[0-9a-fA-F]{6}\z/

    # Miscellaneous

    RELEASE_TAG_VERSION = /\A(?=.{1,191}$)/
    ANSI_COLOR_CODE     = /\x1B\[(([0-9]{1,2})?(;)?([0-9]{1,2})?)?[m,K,H,f,J]/
    ONLY_DIGITS         = /\A\d+\z/
    # A request UUID
    UUID                = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
    # An ISO 8601 time ending in an explicit zone offset
    ISO8601_ZONE_OFFSET = /(?:Z|[+-]\d{2}:\d{2})\z/
    # A key whose value is a secret, masked in stored and displayed payloads
    SENSITIVE_KEY       = /(?:authorization|cookie|password|credential|signature|(?:api[_-]?key|token|secret)\z)/i
    # The "{描述}" description placeholder of the README template
    README_DESCRIPTION_PLACEHOLDER = /\{([一-龥]|.|\n|\r)*?\}/
    # A templates.ticket.<type_name> key segment
    TEMPLATE_TYPE_KEY   = /\A[a-z][a-z0-9_]*\z/i

    # Search

    # A word of indexed text: letters and digits, inner apostrophes included
    SEARCH_WORD    = /[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/
    # One "'lexeme':positions" entry of a PostgreSQL tsvector text
    TSVECTOR_ENTRY = /'((?:''|[^'])+)':(\d+)/

    # Hosts / HTTP

    # A DNS host name (RFC 1123 labels, 253 characters at most)
    HOSTNAME             = /\A(?=.{1,253}\z)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\z/i
    # An IPv4 / IPv6 address, optionally with a CIDR prefix length
    IP_OR_CIDR           = %r{\A[\h:.]+(?:/\d{1,3})?\z}
    # RFC 9110 header field-name characters
    HTTP_HEADER_NAME     = /\A[A-Za-z0-9!#$%&'*+.^_`|~-]+\z/
    # A path on this host: one leading slash, no scheme or host; may carry a query
    LOCAL_PATH           = %r{\A/(?!/)\S*\z}
    # Characters an OAuth client name may not contain (it shows on the
    # consent page and in Markdown email): all but letters, digits and a few separators
    OAUTH_CLIENT_NAME_DISALLOWED = /[^\p{L}\p{M}\p{N}\p{Zs}._\-+&'()]/

    # SSH public key line ("ssh-ed25519 AAAA…", "ecdsa-sha2-nistp256 AAAA…")
    SSH_PUBLIC_KEY = /(ssh|ecdsa)-(sha2)?.{3,9} \S{20,}/

    # CI/CD

    # A job name or check key; a check's full name is "<job>/<check>"
    CICD_NAME_SOURCE    = '[a-z0-9][a-z0-9_.-]{0,63}'
    CICD_NAME           = /\A#{CICD_NAME_SOURCE}\z/
    CICD_CHECK_NAME     = %r{\A#{CICD_NAME_SOURCE}/#{CICD_NAME_SOURCE}\z}
    # The source of a run: the team integration that reported it
    CICD_SOURCE_KEY     = /\Acicd_integration:[1-9][0-9]*\z/

    # One element of a varchar ARRAY as PostgreSQL prints it
    PG_VARCHAR_LITERAL_SOURCE = "'(?:[^']|'')*'::character varying"
    PG_VARCHAR_LIST_SOURCE = "#{PG_VARCHAR_LITERAL_SOURCE}(?:, #{PG_VARCHAR_LITERAL_SOURCE})*"
    PG_VARCHAR_LITERAL = /#{PG_VARCHAR_LITERAL_SOURCE}/
    # A varchar ARRAY cast to text[] as a whole, with or without its own parentheses
    PG_GROUPED_VARCHAR_ARRAY = /\(ARRAY\[(#{PG_VARCHAR_LIST_SOURCE})\]\)::text\[\]/
    PG_VARCHAR_ARRAY = /ARRAY\[(#{PG_VARCHAR_LIST_SOURCE})\]::text\[\]/
  end
end
