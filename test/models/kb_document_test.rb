# frozen_string_literal: true

require 'test_helper'

class KbDocumentTest < ActiveSupport::TestCase
  setup do
    @user = IntegrationTests::Fixtures.administrator
    # Creating a team hands it to Teams::ManageJob for the after-create work
    # (the sample knowledge-base document among it): the job runs by hand,
    # not through a queue
    handed = capture_enqueues(Teams::ManageJob)
    @team = IntegrationTests::Fixtures.create_team('itest-kb-storage')
    handed.each { |action, team_id| Teams::ManageJob.perform_now(action, team_id) }
    @service = KnowledgeBases::DocService.new(@team, @user)
    @document = KnowledgeBases::SpaceService.new(@team, @user)
      .create_document!(name: "Storage #{SecureRandom.hex(4)}", parent_id: 0)
    @entry = @document.kb_entry
  end

  teardown do
    restore_singleton_method(Teams::ManageJob, :perform_later)
  end

  test 'Document resolves to KbDocument through the entry polymorphic association' do
    assert_equal 'Document', @entry.entry_type
    assert_instance_of KbDocument, @entry.reload.target
    assert_equal @entry.id, @document.reload.kb_entry.id
    assert_equal @team.id, @entry.target.team_id
    assert_nil @document.content_saved_at
  end

  test 'body limit counts UTF-8 bytes rather than characters' do
    @document.body = 'a' * KbDocument::MAX_BODY_BYTES
    assert @document.valid?
    @document.body = '界' * (KbDocument::MAX_BODY_BYTES / 3 + 1)
    assert_not @document.valid?
    assert @document.errors[:body].present?
  end

  test 'PostgreSQL maintains the search vector when body or entry title changes' do
    @service.update(@entry, content: 'quasar')
    assert indexed?('quasar')
    KnowledgeBases::EntryService.new(@team, @user, name: 'Nebula guide').update_entry(@entry)
    assert_equal 'Nebula guide', @document.reload.title
    assert indexed?('nebula')
    @service.update(@entry, content: 'pulsar')
    assert indexed?('pulsar')
    assert_not indexed?('quasar')
  end

  test 'full text indexes only the configured body prefix while preserving the full source' do
    body = ' ' * 262144 + 'beyondcapmarker'
    @service.update(@entry, content: body)
    assert_equal body, @document.reload.body
    assert_not indexed?('beyondcapmarker')
  end

  test 'stale editors cannot overwrite content and unversioned API saves still work' do
    version = @document.lock_version
    @service.update(@entry, content: 'first editor', lock_version: version)
    assert_raises(ActiveRecord::StaleObjectError) do
      @service.update(@entry, content: 'stale editor', lock_version: version)
    end
    assert_equal 'first editor', @document.reload.body
    @service.update(@entry, content: 'unversioned client')
    assert_equal 'unversioned client', @document.reload.body
    assert @document.content_saved_at
    assert_equal @user.id, @document.updated_by_id
  end

  test 'content and entry timestamps roll back when activity recording fails' do
    timestamp = @entry.updated_at
    @service.define_singleton_method(:record_activity) { |*| raise IOError, 'activity failed' }
    assert_raises(IOError) { @service.update(@entry, content: 'must roll back') }
    assert_equal '', @document.reload.body
    assert_nil @document.content_saved_at
    assert_equal timestamp, @entry.reload.updated_at
  end

  test 'drafts are offered only before the first content save' do
    @service.save_draft(@entry, content: 'draft')
    assert_equal 'draft', @service.edit(@entry)[:content]
    assert_includes @service.draft_entry_ids, @entry.id
    @service.update(@entry, content: '')
    assert_nil @service.read_draft(@entry)
    assert_equal '', @service.edit(@entry)[:content]
    assert_not @service.edit(@entry)[:is_new]
    assert_raises(KnowledgeBases::DocFileError) { @service.save_draft(@entry, content: 'late draft') }
  end

  test 'soft deletion preserves content, restoration revives it and hard deletion removes both rows' do
    @service.update(@entry, content: 'keep through recycling')
    entries = KnowledgeBases::EntryService.new(@team, @user)
    entries.delete_document_entry(@entry)
    assert @entry.reload.deleted?
    assert_equal 'keep through recycling', @document.reload.body
    entries.restore_entry(@entry)
    assert_not @entry.reload.deleted?
    entries.hard_destroy!(@entry)
    assert_not KbEntry.exists?(@entry.id)
    assert_not KbDocument.exists?(@document.id)
  end

  test 'new teams receive a saved database-backed sample without a hidden Git repository' do
    assert @team.kb_documents.where.not(content_saved_at: nil).exists?
    assert_empty Repo.where(team_id: @team.id), 'no repository backs the team knowledge base'
  end

  private

  def indexed?(query)
    @team.kb_documents.where(id: @document.id)
      .where("search_document @@ plainto_tsquery('english', ?)", query).exists?
  end
end
