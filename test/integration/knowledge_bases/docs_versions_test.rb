# frozen_string_literal: true

require_relative '../../test_helper'
require 'tempfile'

class KnowledgeBaseDocsVersionsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-kb-versions') }

  def test_document_file_history_export_and_markdown_import
    entry = IntegrationTests::Fixtures.kb_doc(team, name: "itest-versioned-doc-#{SecureRandom.hex(3)}",
                                                    user: administrator)
    space = entry.target
    docs = KnowledgeBases::DocService.new(team, administrator)
    docs.update(entry, content: 'itest knowledge base version one')
    docs.update(entry, content: 'itest knowledge base version two')

    node = Repos::Wikis::ReadService.new(team, administrator, space).nodes.find_by!(name: entry.name)
    versions = Repos::Wikis::VersionService.new(team, administrator, space, {}).versions.first
    assert_operator versions.size, :>=, 2
    latest = Repos::Wikis::VersionService.new(team, administrator, space, {}).commit(versions.first[:version_id])
    assert latest[:diffs].any? { |diff| diff[:cur_content].to_s.include?('version two') }

    exported = Repos::Wikis::ExportService.new(team, administrator, space, {}).export_markdown
    assert_equal 200, exported[:code]
    assert File.file?(exported[:file_path])
    assert_match(/\.zip\z/, exported[:filename])

    tempfile = Tempfile.new([ 'itest-kb-import', '.md' ])
    tempfile.write('itest imported knowledge base file')
    tempfile.flush
    upload = ActionDispatch::Http::UploadedFile.new(
      tempfile:, filename: "itest-import-#{SecureRandom.hex(3)}.md", type: 'text/markdown'
    )
    Repos::Wikis::ImportService.new(team, administrator, space, file: upload).import

    imported_name = File.basename(upload.original_filename, '.md')
    imported_node = Repos::Wikis::ReadService.new(team, administrator, space).nodes.find_by!(name: imported_name)
    assert imported_node.file?
    imported_page = space.wiki.get_wiki_page(imported_node.git_path, sha: Gitskiff::Wiki::BRANCH, type: :blob)
    assert_includes imported_page.content,
                    'imported knowledge base file'
    assert node.reload.file?
  ensure
    tempfile&.close!
  end
end
