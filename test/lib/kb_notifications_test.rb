# frozen_string_literal: true

require 'test_helper'

class KbNotificationsTest < ActiveSupport::TestCase
  def doc(**attrs)
    KbEntry.new(entry_type: 'Document', name: 'architecture.md', **attrs)
  end

  test 'KB mention eligibility checks document access and rejects protected or deleted documents' do
    reader = User.new(id: 101)
    outsider = User.new(id: 102)
    entry = doc
    entry.define_singleton_method(:can_read?) { |user| user.id == 101 }
    eligibility = Mentions::Eligibility.new(entry)
    assert_equal [ reader ], eligibility.readable([ reader, outsider ])
    entry.password = 'protected'
    assert_empty eligibility.readable([ reader ])
    entry.password = nil
    entry.deleted_at = Time.current
    assert_empty eligibility.readable([ reader ])
  end

  test 'KB events are database only and do not fan out to integrations' do
    %w[kb.comment_created kb.comment_mentions_added].each do |key|
      definition = EventBus::Registry.fetch!(key)
      assert_equal [ 'database' ], definition[:available_channels]
      assert_equal false, definition[:integrations]
      assert_equal 'comment.created', definition[:preference_key]
    end
  end

  test 'KB notifications present the document title instead of a commit fallback' do
    payload = {
      'event' => 'kb.comment_created', 'actor' => { 'name' => 'Bob' },
      'subject' => { 'target_type' => 'KbEntry', 'target_title' => 'architecture.md',
                     'body' => '@demo-alice please review the deployment notes.',
                     'url' => 'http://gitskiff.test/demo-team/kb/docs/42#comment_7' }
    }
    I18n.with_locale(:en) do
      presentation = EventBus::Presenters::CommentPresenter.new(payload).call
      assert_equal 'Bob commented on document architecture.md', presentation['title']
      assert_includes presentation['body_md'], '@demo-alice'
      assert_includes presentation['url'], '/demo-team/kb/docs/42#comment_7'
      payload['event'] = 'kb.comment_mentions_added'
      assert_includes EventBus::Presenters::CommentPresenter.new(payload).call['title'], 'mentioned you'
    end
  end
end
