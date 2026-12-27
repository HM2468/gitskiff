# frozen_string_literal: true

require_relative '../../test_helper'

# Code search of one repository on the Web (git-grep through Gitaly) and the
# bounds that keep it from taking the node down.
class RepoCodeSearchIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-code-search', members: { bob => TeamRole::MEMBER })
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'code-search', user: administrator,
                                                 files: { 'src/app.txt' => "first\nNeedle <b>(a+)+</b>\nlast\n",
                                                          'many.txt' => "haystack\n" * 150 })
  end
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-code-search-outsider') }

  def teardown
    Repos::CodeSearchLimiter.redis.del(Repos::CodeSearchLimiter::KEY)
    super
  end

  def search(query, **params)
    get "/#{repo.path_with_namespace}/search", params: { q: query, **params }
  end

  def test_finds_a_literal_string_and_escapes_the_line
    sign_in bob

    search 'Needle <b>(a+)+'
    assert_response :success
    assert_select 'section header a', 'src/app.txt'
    assert_select 'section .code-line.is-selected .code-lc', 'Needle <b>(a+)+</b>'
    assert_select 'section .code-lc b', false
    assert_select '[data-controller=search-highlight][data-search-highlight-text-value=?]', 'Needle <b>(a+)+'

    # A pattern is only ever a string
    search 'f.rst'
    assert_response :success
    assert_select 'section', false
  end

  def test_matches_case_unless_told_to_ignore_it
    sign_in bob

    search 'needle'
    assert_response :success
    assert_select 'section', false
    assert_select 'input[type=checkbox][name=case_sensitive][checked]'

    search 'needle', case_sensitive: '0'
    assert_response :success
    assert_select 'section .code-line.is-selected .code-ln[data-line="2"]'
    assert_select 'input[type=checkbox][name=case_sensitive]:not([checked])'
  end

  def test_the_ref_dropdown_keeps_the_query_and_the_case_option
    sign_in bob

    search 'needle', case_sensitive: '0'
    assert_select '[data-controller=ref-selector]' do |selectors|
      template = selectors.first['data-ref-selector-url-template-value']
      assert_equal "/#{repo.path_with_namespace}/search?case_sensitive=0&q=needle&ref={ref}", template
    end
  end

  def test_a_result_opens_the_file_on_the_line_with_the_query_marked
    sign_in bob

    search 'needle', case_sensitive: '0'
    href = css_select('section header a').first['href']
    assert_match(/q=needle/, href)
    assert_match(/case_sensitive=0/, href)
    assert href.end_with?('#L2'), href

    get href.delete_suffix('#L2')
    assert_response :success
    assert_select '.blob-code-view [data-controller=search-highlight][data-search-highlight-text-value=needle]'
    assert_select '[data-search-highlight-case-sensitive-value=false]'
  end

  def test_stops_at_the_match_limit
    sign_in bob

    search 'haystack'
    assert_response :success
    assert_select 'section .code-line.is-selected', Repos::CodeSearchService::MAX_MATCHES
    assert_includes response.body, I18n.t('repos.code_search.truncated')
  end

  def test_refuses_short_queries_and_unknown_refs
    sign_in bob

    search 'ne'
    assert_response :unprocessable_entity
    search 'needle', ref: 'no-such-ref'
    assert_response :not_found
  end

  def test_refuses_a_search_over_the_concurrency_limits
    sign_in bob
    limiter = Repos::CodeSearchLimiter
    hold = ->(member) { limiter.redis.zadd(limiter::KEY, Time.current.to_i + limiter::TTL, member) }

    hold.call(bob.id)
    search 'needle'
    assert_response :too_many_requests
    assert_includes response.body, CGI.escapeHTML(I18n.t('repos.code_search.errors.user_busy'))

    limiter.redis.del(limiter::KEY)
    limiter::MAX_RUNNING.times { |i| hold.call("other-#{i}") }
    search 'needle'
    assert_response :too_many_requests
    assert_equal limiter::MAX_RUNNING, limiter.redis.zcard(limiter::KEY)
  end

  def test_a_slot_is_freed_after_the_search
    sign_in bob

    search 'needle'
    assert_response :success
    assert_equal 0, Repos::CodeSearchLimiter.redis.zcard(Repos::CodeSearchLimiter::KEY)
  end

  def test_hides_a_private_repository_from_outsiders
    sign_in outsider

    search 'needle'
    assert_response :not_found
  end
end
