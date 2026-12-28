# frozen_string_literal: true

# Times are UTC on the server; pages show them in the viewer's browser zone.
# local_time_tag renders <time datetime="…Z"> plus a labeled UTC fallback, and
# the local-time Stimulus controller (lib/time_format.js) rewrites it with the
# same locale formats as l(time). See docs/coding_rules_general.md "Time zones".
module TimeHelper
  TIME_FORMATS = %i[default short with_seconds].freeze
  DATE_FORMATS = { date: :default, date_long: :long, date_short: :short }.freeze
  RELATIVE_KEYS = %w[just_now minutes_ago hours_ago days_ago months_ago years_ago].freeze

  # format: :default / :short / :with_seconds (time formats), :date /
  # :date_long / :date_short (the local day of the instant) or :relative
  # ("5 minutes ago"). Extra options become <time> attributes.
  def local_time_tag(time, format: :short, **options)
    return if time.blank?

    time = time.in_time_zone('UTC')
    tag.time(local_time_fallback(time, format),
             datetime: time.iso8601,
             title: "#{l(time, format: :with_seconds)} UTC",
             **options.except(:data),
             data: { controller: 'local-time', local_time_format_value: format, **options.fetch(:data, {}) })
  end

  # Plain labeled UTC text, for places that cannot hold a <time> element
  # (HTML attributes such as title).
  def utc_time_text(time, format: :default)
    return if time.blank?

    local_time_fallback(time.in_time_zone('UTC'), format)
  end

  # The strftime patterns and relative strings the browser formats with,
  # rendered once per page (layouts/_local_time_config).
  def local_time_config
    {
      locale: I18n.locale,
      time_formats: TIME_FORMATS.index_with { |name| t("time.formats.#{name}") },
      date_formats: DATE_FORMATS.values.index_with { |name| t("date.formats.#{name}") },
      relative: RELATIVE_KEYS.index_with { |key| plural_forms(t("repos.time_ago.#{key}")) }
    }
  end

  private

  # Without JS (and before the controller connects) the text is explicit UTC;
  # a relative time is zone-independent, so its fallback is already right.
  def local_time_fallback(time, format)
    return time_ago_label(time) if format.to_sym == :relative

    date_format = DATE_FORMATS[format.to_sym]
    text = date_format ? l(time.to_date, format: date_format) : l(time, format: format.to_sym)
    "#{text} UTC"
  end

  # { one:, other: } for the JS Intl.PluralRules lookup; single-form locales
  # (zh-CN) give a plain string.
  def plural_forms(value)
    value.is_a?(Hash) ? value.slice(:zero, :one, :two, :few, :many, :other) : { other: value }
  end
end
