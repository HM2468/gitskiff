# frozen_string_literal: true

# repos.type was the STI column of KnowledgeBase < Repo, the hidden Git
# repository a team knowledge base used to live in. Team documents are in
# PostgreSQL now (kb_documents, docs/design/knowledge_base_storage.md), no row holds
# a type any more, and Repo is a plain model again.
class RemoveTypeFromRepos < ActiveRecord::Migration[8.1]
  def change
    remove_index :repos, :type, name: :idx_repos_type
    remove_column :repos, :type, :string, limit: 64
  end
end
