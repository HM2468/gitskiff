# frozen_string_literal: true

# Built-in description templates shipped in config/locales/templates.<locale>.yml
# under `templates`: one entry per TeamTemplate kind (`templates.<kind>`),
# `templates.readme` for a new repository's README and `templates.ticket.<type_name>`
# per ticket type. The single entry point for reading them; teams override them
# through TeamTemplate (see TeamTemplates::Resolver).
module SystemTemplates
  # Keys mirror TeamTemplate::KINDS; literals because app/lib is loaded
  # before models.
  TICKET  = 'ticket'
  README = 'readme'
  KIND_KEYS = {
    'pull_request' => 'templates.pull_request',
    'repo_wiki'    => 'templates.repo_wiki',
    'kb_doc'       => 'templates.kb_doc',
    README         => 'templates.readme'
  }.freeze
  TICKET_KEY_PREFIX = 'templates.ticket.'
  TICKET_FALLBACK_KEY = "#{TICKET_KEY_PREFIX}general"
  # type_name values that can address a templates.ticket.<type_name> entry.
  TYPE_KEY_FORMAT = /\A[a-z][a-z0-9_]*\z/i

  module_function

  # type_name is only used for kind = ticket. Falls back to the default
  # locale's text, then to an empty string.
  def fetch(kind, type_name: nil, locale: I18n.locale)
    key = kind == TICKET ? ticket_key(type_name) : KIND_KEYS.fetch(kind)
    translate(key, locale)
  end

  # The available locale matching `locale` (a Symbol or a String, as params
  # carry it), else the default locale.
  def locale_for(locale)
    I18n.available_locales.find { |l| l.to_s == locale.to_s } || I18n.default_locale
  end

  # Dedicated templates.ticket.<type_name> entry when present (in any
  # available locale), otherwise templates.ticket.general (custom team types).
  def ticket_key(type_name)
    name = type_name.to_s
    return TICKET_FALLBACK_KEY unless TYPE_KEY_FORMAT.match?(name)

    key = "#{TICKET_KEY_PREFIX}#{name.downcase}"
    I18n.available_locales.any? { |l| I18n.exists?(key, l) } ? key : TICKET_FALLBACK_KEY
  end

  def translate(key, locale)
    locale = locale_for(locale)
    return I18n.t(key, locale:) if I18n.exists?(key, locale)
    return I18n.t(key, locale: I18n.default_locale) if I18n.exists?(key, I18n.default_locale)

    ''
  end
end
