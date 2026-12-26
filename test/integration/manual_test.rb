# frozen_string_literal: true

require 'test_helper'

# The user manual (Manual): every page renders in both locales, the flyout menu
# lists them all, and an article reads the same in both — the same sections,
# block types in the same order and table shapes — so neither language can
# drift from the other.
class ManualIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:reader) { IntegrationTests::Fixtures.create_user('itest-manual') }

  teardown { Users::LocaleService.new(reader.id).set('en') }

  def manual_path(doc = nil) = "/manual#{"/#{doc}" if doc}"

  def test_every_page_renders_in_both_locales
    sign_in reader
    %w[en zh-CN].each do |locale|
      Users::LocaleService.new(reader.id).set(locale)
      Manual.pages.each do |page|
        get manual_path(page[:key])
        assert_response :success, "#{page[:key]} (#{locale})"
        assert_includes response.body, I18n.t("manuals.#{page[:key]}.title", locale:)
      end
    end
  end

  # A code block highlights its language (the label: http / json / ruby);
  # an unknown one, like a commit message, stays plain text
  def test_code_blocks_are_highlighted_by_their_language
    sign_in reader
    get manual_path(:webhooks)
    assert_select '.code-block pre.highlight', minimum: 3
    assert_select '.code-block pre.highlight span.nl', minimum: 1, message: 'JSON keys are tokens'
    assert_select '.code-block pre.highlight span.k', minimum: 1, message: 'Ruby keywords are tokens'

    get manual_path(:tickets)
    assert_select '.code-block pre.highlight', 1
    assert_select '.code-block pre.highlight span.k', 0, 'a commit message has no keywords'

    # An example the lexer cannot read shows as an error token (red): keep
    # every example valid for its language
    Manual.pages.each do |page|
      get manual_path(page[:key])
      assert_select '.code-block pre.highlight span.err', 0, "#{page[:key]}: a code example the lexer rejects"
    end
  end

  def test_the_flyout_menu_lists_every_page
    sign_in reader
    get manual_path
    assert_response :success
    paths = Manual.pages.map { |page| manual_path(page[:key]) }
    listed = css_select('nav.flyout-menu-tabs a').map { |link| link['href'] } & paths
    assert_equal paths, listed, 'the table of contents lists every page in its order'
    paths.each { |path| assert_select "nav.flyout-menu-tabs a[href='#{path}']", 1 }
  end

  def test_legacy_manual_url_keeps_the_page_and_query
    sign_in reader
    get "/#{reader.username}/home/manual/repo_roles", params: { role: 'developer' }
    assert_response :moved_permanently
    assert_redirected_to '/manual/repo_roles?role=developer'
  end

  def test_articles_have_the_same_shape_in_both_locales
    Manual.pages.reject { |page| page[:partial] }.each do |page|
      en, zh = %i[en zh-CN].map { |locale| I18n.t("manuals.#{page[:key]}", locale:) }
      assert en[:sections].present?, "#{page[:key]} has sections"
      assert_equal shape(en), shape(zh), "#{page[:key]}: the Chinese article mirrors the English one"
    end
  end

  private

  # Per section the block types, a list's length and a table's column counts
  def shape(article)
    article[:sections].map do |section|
      section[:blocks].map do |block|
        type = (block.keys & Manual::ARTICLE_BLOCKS).sole
        case type
        when :ul    then [ type, block[:ul].size ]
        when :table then [ type, block[:table][:head].size, block[:table][:rows].map(&:size) ]
        else [ type ]
        end
      end
    end
  end
end
