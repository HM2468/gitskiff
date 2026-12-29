# frozen_string_literal: true

class SystemSetting
  # Declares every section the admin panel may store: an optional switch and
  # typed fields whose defaults fall back to config/settings.yml. Rows, keys
  # and fields outside the registry are never read or written. A field whose
  # name ends in _secret is stored encrypted.
  #
  # Only settings read at the time of use belong here; anything fixed at boot
  # (host, secrets, infrastructure connections) stays in settings.yml / ENV.
  module Registry
    TYPES = %i[string integer boolean enum].freeze

    SECRET_SUFFIX = '_secret'

    Field = Data.define(:name, :type, :default, :required, :range, :options) do
      def secret? = name.to_s.end_with?(SECRET_SUFFIX)

      def default_value = cast(default&.call)

      # JSON / YAML input to the stored type; nil when blank. A value that does
      # not parse is kept as is so validation reports it.
      def cast(raw)
        return nil if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

        case type
        when :integer then raw.is_a?(Integer) ? raw : Integer(raw.to_s.strip, 10)
        when :boolean then [ true, false ].include?(raw) ? raw : { 'true' => true, 'false' => false }.fetch(raw.to_s, raw)
        else raw.is_a?(String) || raw.is_a?(Numeric) ? raw.to_s.strip : raw
        end
      rescue ArgumentError, TypeError
        raw
      end

      # [error_type, options] for ActiveModel::Errors#add, nil when valid
      def error_for(value)
        return (required ? [ :blank ] : nil) if value.nil?

        case type
        when :string, :enum
          return [ :invalid ] unless value.is_a?(String)
        when :boolean
          return [ :inclusion ] unless [ true, false ].include?(value)
        end

        case type
        when :integer
          return [ :not_an_integer ] unless value.is_a?(Integer)
          return [ :greater_than_or_equal_to, { count: range.min } ] if range && value < range.min
          [ :less_than_or_equal_to, { count: range.max } ] if range && value > range.max
        when :enum
          [ :inclusion ] unless options.include?(value)
        end
      end
    end

    # A toggle section has a leading boolean "enabled" field, its on/off switch
    Section = Data.define(:key, :toggle, :fields)

    class SectionBuilder
      attr_reader :fields

      def initialize(toggle:, default_enabled:)
        @fields = {}
        @fields[:enabled] = Field.new(name: :enabled, type: :boolean, default: default_enabled, required: true,
                                      range: nil, options: nil) if toggle
      end

      def field(name, type, default: nil, required: false, range: nil, options: nil)
        raise ArgumentError, "unknown setting type #{type}" unless TYPES.include?(type)
        raise ArgumentError, 'enabled is declared with toggle: true' if name == :enabled

        @fields[name] = Field.new(name:, type:, default:, required:, range:, options: options&.freeze)
      end
    end

    @sections = {}

    class << self
      def section(key, toggle: false, default_enabled: nil, &block)
        builder = SectionBuilder.new(toggle:, default_enabled:)
        builder.instance_eval(&block) if block
        @sections[key] = Section.new(key:, toggle:, fields: builder.fields.freeze)
      end

      def sections = @sections.values

      def fetch(key) = @sections.fetch(key.to_sym)

      # Lookup for untrusted input (route params): no symbol creation
      def find(key) = @sections.values.find { |s| s.key.to_s == key.to_s }

      def keys = @sections.keys.map(&:to_s)
    end

    section :general do
      field :site_name, :string, required: true, default: -> { Settings.gitskiff.site_name }
      field :show_contribution_calendar, :boolean, required: true, default: -> { true }
    end

    section :signup, toggle: true, default_enabled: -> { Settings.gitskiff.signup_enabled }

    # Git clients without credentials (anonymous HTTP pulls, deploy keys, raw
    # files) may pull public repositories (Repo#public_to?). Web pages always
    # need signing in; a public repository is public to signed-in users.
    section :anonymous_git_access, toggle: true, default_enabled: -> { Settings.gitskiff.anonymous_git_access_enabled }

    section :mail, toggle: true, default_enabled: -> { true } do
      field :from,                 :string,  required: true, default: -> { Settings.mailer.from }
      field :address,              :string,  required: true, default: -> { Settings.mailer.smtp.address }
      field :port,                 :integer, required: true, range: 1..65_535, default: -> { Settings.mailer.smtp.port }
      field :domain,               :string,  default: -> { Settings.mailer.smtp.domain }
      field :authentication,       :enum,    required: true, options: %w[none plain login cram_md5],
                                             default: -> { Settings.mailer.smtp.authentication.presence || 'none' }
      field :user_name,            :string,  default: -> { Settings.mailer.smtp.user_name }
      field :password_secret,      :string,  default: -> { Settings.mailer.smtp.password }
      field :enable_starttls_auto, :boolean, default: -> { Settings.mailer.smtp.enable_starttls_auto }
      field :tls,                  :boolean, default: -> { false }
      field :openssl_verify_mode,  :enum,    required: true, options: %w[peer none], default: -> { 'peer' }
    end

    section :retention do
      field :inbox_read_days,           :integer, required: true, range: 1..3650,
                                                  default: -> { Settings.gitskiff.inbox.read_retention_days }
      field :inbox_unread_days,         :integer, required: true, range: 1..3650,
                                                  default: -> { Settings.gitskiff.inbox.unread_retention_days }
      field :notify_delivery_days,      :integer, required: true, range: 1..3650,
                                                  default: -> { Settings.gitskiff.notify.delivery_retention_days }
      field :oauth_dynamic_client_days, :integer, required: true, range: 1..3650,
                                                  default: -> { Settings.gitskiff.oauth.dynamic_client_retention_days }
      field :git_trash_days,            :integer, required: true, range: 1..3650,
                                                  default: -> { Settings.gitskiff.git.trash_retention_days }
    end

    # Private-network CI servers outbound CI/CD triggers may reach (public
    # hosts always may): host names or IP ranges, separated by commas or
    # spaces. Parsed by Cicd::AllowedHosts.
    section :cicd do
      field :allowed_hosts, :string, default: -> { '' }
    end

    # Limits Gitaly applies when it computes diffs for the Web, API and PRs
    # (CommitDiffRequest), per request. The upper bounds are Gitaly's own caps
    # (internal/gitaly/diff/diff.go): a larger value would be clamped there.
    # max_patch_bytes: one file's patch at or above it comes back without a
    # body (too_large). max_files / max_lines: a diff beyond them is cut off
    # (overflow); the byte total Gitaly stops at follows max_files
    # (GitObject::DiffCollection.limits).
    # files_per_page: how many files the Web diff pages load at a time.
    section :git_diff_limit do
      field :max_patch_bytes, :integer, required: true, range: 10_240..GitObject::Diff::MAX_PATCH_BYTES_UPPER_BOUND,
                                        default: -> { GitObject::Diff::DEFAULT_MAX_PATCH_BYTES }
      field :max_files,       :integer, required: true, range: 1..5000,    default: -> { 500 }
      field :max_lines,       :integer, required: true, range: 1..250_000, default: -> { 50_000 }
      field :files_per_page,  :integer, required: true, range: 1..PageSizes::PAGE_SIZE_MAX,
                                        default: -> { PageSizes::PAGE_SIZE_SM }
    end

    section :limits do
      field :bulk_push_refs_threshold, :integer, required: true, range: 1..100_000, default: -> { 10 }
      field :repo_concurrency_quota,  :integer, required: true, range: 1..1000,
                                                default: -> { Settings.gitskiff.repo_concurrency_quota }
    end

    # Server-side repository backups (RepoBackups::Schedule): when they run and
    # how many at once. Where they go is gitaly's [backup] config
    # (GITALY_BACKUP_URL), fixed at boot. The window and the full-backup day
    # are the local time of time_zone (an IANA name); the server runs in UTC.
    section :repo_backup, toggle: true, default_enabled: -> { false } do
      field :time_zone,               :string,  required: true, default: -> { Gitskiff::CronTimeZone.name }
      field :window_start_hour,       :integer, required: true, range: 0..23, default: -> { 1 }
      field :window_end_hour,         :integer, required: true, range: 0..23, default: -> { 6 }
      field :full_backup_wday,        :integer, required: true, range: 0..6,  default: -> { 0 }
      field :max_chain_days,          :integer, required: true, range: 1..365, default: -> { 7 }
      field :concurrency_per_storage, :integer, required: true, range: 1..32, default: -> { 2 }
      field :verify_sample_size,      :integer, required: true, range: 0..100, default: -> { 3 }
    end
  end
end
