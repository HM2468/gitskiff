# frozen_string_literal: true

# Built-in description templates shipped in templates/<BASE>.<locale>.md.
# The single entry point for reading them; teams override them through
# TeamTemplate (see TeamTemplates::Resolver).
module SystemTemplates
  # Keys mirror TeamTemplate::KINDS; literals because app/lib is loaded
  # before models.
  TICKET = 'ticket'
  FILES = {
    'pull_request' => 'PULL_REQUEST',
    'repo_wiki'    => 'WIKI_PAGE',
    'kb_doc'       => 'KB_DOC'
  }.freeze
  TICKET_FALLBACK = 'TICKET_GENERAL'

  module_function

  # type_name is only used for kind = ticket. Falls back to the default
  # locale's file, then to an empty string.
  def fetch(kind, type_name: nil, locale: I18n.locale)
    base = kind == TICKET ? ticket_file(type_name) : FILES.fetch(kind)
    Rails.cache.fetch(CacheKey.system_template(base, locale), expires_in: 1.day) do
      path = [ locale, I18n.default_locale ].uniq
                                            .map { |l| Rails.root.join('templates', "#{base}.#{l}.md") }
                                            .find(&:exist?)
      path ? File.read(path) : ''
    end
  end

  # Dedicated TICKET_<TYPE> file when present, otherwise TICKET_GENERAL
  # (custom team types).
  def ticket_file(type_name)
    name = "TICKET_#{type_name.to_s.upcase}"
    type_name.present? && Dir.glob(Rails.root.join('templates', "#{name}.*.md")).any? ? name : TICKET_FALLBACK
  end
end
