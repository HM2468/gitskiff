# frozen_string_literal: true

require 'test_helper'

class SystemTemplatesTest < ActiveSupport::TestCase
  TICKET_TYPES = %w[general issue bug chore feature vulnerability repo_issue].freeze

  test 'every kind and the README resolve to the template of each locale' do
    (TeamTemplate::NAMED_KINDS + [ SystemTemplates::README ]).each do |kind|
      I18n.available_locales.each do |locale|
        content = SystemTemplates.fetch(kind, locale:)
        assert content.present?, "no #{kind} template in #{locale}"
        assert_equal I18n.t("templates.#{kind}", locale:), content
      end
    end

    refute_equal SystemTemplates.fetch(TeamTemplate::KIND_PULL_REQUEST, locale: :en),
                 SystemTemplates.fetch(TeamTemplate::KIND_PULL_REQUEST, locale: :'zh-CN')
  end

  test 'ticket templates resolve per ticket type and fall back to general' do
    TICKET_TYPES.each do |type_name|
      expected = I18n.t("templates.ticket.#{type_name}")
      assert_equal expected, SystemTemplates.fetch(TeamTemplate::KIND_TICKET, type_name:)
      assert_equal expected, SystemTemplates.fetch(TeamTemplate::KIND_TICKET, type_name: type_name.capitalize)
    end

    general = I18n.t('templates.ticket.general')
    [ 'custom_type', 'with space!', '', nil ].each do |type_name|
      assert_equal general, SystemTemplates.fetch(TeamTemplate::KIND_TICKET, type_name:)
    end
  end

  test 'an unknown or missing locale falls back to the default locale' do
    default = SystemTemplates.fetch(TeamTemplate::KIND_KB_DOC, locale: I18n.default_locale)

    [ 'xx', '', nil ].each do |locale|
      assert_equal default, SystemTemplates.fetch(TeamTemplate::KIND_KB_DOC, locale:)
    end
  end

  test 'fetch returns a fresh string every call so callers may mutate it' do
    copy = SystemTemplates.fetch(SystemTemplates::README)
    copy.sub!('REPO_NAME', 'demo')

    refute_equal copy, SystemTemplates.fetch(SystemTemplates::README)
  end

  test 'Repo#init_readme_content substitutes the name and description for the locale' do
    repo = Repo.new(name: 'demo', description: 'A demo project')

    readme = repo.init_readme_content('zh-CN')
    assert_includes readme, '# demo'
    assert_includes readme, 'A demo project'

    assert_equal SystemTemplates.fetch(SystemTemplates::README, locale: 'zh-CN').sub('REPO_NAME', 'demo'),
                 repo.init_readme_content('zh-CN', false)
  end
end
