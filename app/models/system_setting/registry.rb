# frozen_string_literal: true

class SystemSetting
  # Declares every section the admin panel may store: an optional switch and
  # typed fields whose defaults fall back to config/settings.yml. Rows, keys
  # and fields outside the registry are never read or written.
  #
  # Only settings read at the time of use belong here; anything fixed at boot
  # (host, secrets, infrastructure connections) stays in settings.yml / ENV.
  module Registry
    TYPES = %i[string integer boolean enum].freeze

    Field = Data.define(:name, :type, :default, :secret, :required, :range, :options) do
      def default_value = cast(default&.call)

      # Form / YAML input to the stored type; nil when blank. An unparsable
      # integer is kept as is so validation reports it.
      def cast(raw)
        return nil if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

        case type
        when :integer then raw.is_a?(Integer) ? raw : Integer(raw.to_s.strip, 10)
        when :boolean then ActiveModel::Type::Boolean.new.cast(raw)
        else raw.to_s.strip
        end
      rescue ArgumentError
        raw
      end

      # [error_type, options] for ActiveModel::Errors#add, nil when valid
      def error_for(value)
        return (required ? [ :blank ] : nil) if value.nil?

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

    Section = Data.define(:key, :toggle, :default_enabled, :fields) do
      def default_enabled? = toggle && default_enabled&.call == true
      def plain_fields     = fields.values.reject(&:secret)
      def secret_fields    = fields.values.select(&:secret)
    end

    class SectionBuilder
      attr_reader :fields

      def initialize
        @fields = {}
      end

      def field(name, type, default: nil, secret: false, required: false, range: nil, options: nil)
        raise ArgumentError, "unknown setting type #{type}" unless TYPES.include?(type)

        @fields[name] = Field.new(name:, type:, default:, secret:, required:, range:, options: options&.freeze)
      end
    end

    @sections = {}

    class << self
      def section(key, toggle: false, default_enabled: nil, &block)
        builder = SectionBuilder.new
        builder.instance_eval(&block) if block
        @sections[key] = Section.new(key:, toggle:, default_enabled:, fields: builder.fields.freeze)
      end

      def sections = @sections.values

      def fetch(key) = @sections.fetch(key.to_sym)

      # Lookup for untrusted input (route params): no symbol creation
      def find(key) = @sections.values.find { |s| s.key.to_s == key.to_s }

      def keys = @sections.keys.map(&:to_s)
    end

    section :general do
      field :site_name, :string, required: true, default: -> { Settings.gitskiff.site_name }
    end

    section :signup, toggle: true, default_enabled: -> { Settings.gitskiff.signup_enabled }

    section :mail, toggle: true, default_enabled: -> { true } do
      field :from,                 :string,  required: true, default: -> { Settings.mailer.from }
      field :address,              :string,  required: true, default: -> { Settings.mailer.smtp.address }
      field :port,                 :integer, required: true, range: 1..65_535, default: -> { Settings.mailer.smtp.port }
      field :domain,               :string,  default: -> { Settings.mailer.smtp.domain }
      field :authentication,       :enum,    required: true, options: %w[none plain login cram_md5],
                                             default: -> { Settings.mailer.smtp.authentication.presence || 'none' }
      field :user_name,            :string,  default: -> { Settings.mailer.smtp.user_name }
      field :password,             :string,  secret: true, default: -> { Settings.mailer.smtp.password }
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
    end

    section :limits do
      field :push_rules_max_commits,  :integer, required: true, range: 1..10_000,
                                                default: -> { Settings.gitskiff.push_rules_max_commits }
      field :repo_import_daily_limit, :integer, required: true, range: 1..100_000,
                                                default: -> { Settings.gitskiff.git_remote_fetch_queue }
    end
  end
end
