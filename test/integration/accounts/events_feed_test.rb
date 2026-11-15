# frozen_string_literal: true

require_relative '../../test_helper'

# The profile activity feed (GET /profile/:username/events, rendered through
# events/_list → _single_event). An event whose action code was missing from
# EventPresentable::ACTION_NAME_MAP used to blank the verb lookup key, and
# I18n resolved "…action_verb." to the whole verb subtree — dumping the raw
# locale hash into the feed instead of a human sentence. KB doc edits
# (Event::UPDATED on a WikiEntry, KnowledgeBases::BaseService#record_activity)
# are the case that hit it in production.
class EventsFeedIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:owner) { IntegrationTests::Fixtures.create_user('itest-feed') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-feed', members: { owner => TeamRole::DEVELOPER })
  end
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'itest-feed', user: owner) }

  # A KB doc entry plus its UPDATED event, as a doc edit publishes it
  shared_fixture(:doc_event) do
    space = WikiSpace.create!(team:, repo:, name: 'itest feed space',
                              path: "itest-feed-#{SecureRandom.hex(3)}", creator: owner)
    entry = WikiEntry.create!(team:, name: 'webhooks.md', entry_type: 'WikiSpace', target: space, creator: owner)
    Events::Factory.create_activity(entry, Event::UPDATED, owner.id)
  end

  # A PR plus its CREATED activity event (pull_request_callbacks publishes it)
  shared_fixture(:pr_event) do
    pr = IntegrationTests::Fixtures.pull_request(repo, title: 'itest feed pull request', user: owner)
    Event.where(target_type: 'PullRequest', target_id: pr.id).order(:id).last
  end

  def test_updated_wiki_doc_renders_a_verb_not_the_locale_subtree
    doc_event
    sign_in owner

    get "/profile/#{owner.username}/events"
    assert_response :success
    assert_includes response.body, 'updated document'
    refute_includes response.body, '{be_left:'
  end

  def test_wiki_doc_card_links_to_the_doc_with_a_highlighted_anchor
    event = doc_event
    sign_in owner

    get "/profile/#{owner.username}/events"
    assert_response :success

    # The doc name is a visibly highlighted anchor deep-linking into the team
    # KB page (namespace = team complete_path), not the bare show_doc fragment
    anchor = '<a class="font-medium text-blue-500 hover:underline" ' \
             "href=\"/#{team.to_param}/home/knowledge_base?doc=#{event.target_id}\">webhooks.md</a>"
    assert_includes response.body, anchor

    # …and the deep link opens the KB page with the doc loaded in its pane
    get "/#{team.to_param}/home/knowledge_base", params: { doc: event.target_id }
    assert_response :success
    assert_includes response.body, "src=\"/#{team.to_param}/kb/docs/#{event.target_id}\""
  end

  def test_pr_card_links_to_the_pr_with_a_highlighted_anchor
    event = pr_event
    sign_in owner

    get "/profile/#{owner.username}/events"
    assert_response :success

    # Highlighted anchor pointing at the routed PR URL — the segment is
    # singular (pull/:iid, repo_pull_request_path), never pulls/:iid
    pr = event.target
    anchor = "<a href=\"/#{repo.path_with_namespace}/pull/#{pr.iid}\" " \
             'class="font-semibold text-blue-500 hover:underline leading-snug">'
    assert_includes response.body, anchor

    # …and the URL resolves for a team member
    get "/#{repo.path_with_namespace}/pull/#{pr.iid}"
    assert_response :success
  end

  def test_repo_labels_use_the_routed_path_not_the_team_display_name
    # name_with_namespace prefixes the namespace display name (the team NAME,
    # e.g. "Demo Team"), which is not the namespace segment of the repo URL.
    # The feed must label the repo with path_with_namespace so the link text
    # and the href agree.
    team.update_columns(name: 'itest feed display name')
    pr_event
    sign_in owner

    get "/profile/#{owner.username}/events"
    assert_response :success

    repo_label = repo.reload.path_with_namespace
    assert_includes response.body, ">#{repo_label}</a>"
    refute_includes response.body, 'itest feed display name'
  end
end
