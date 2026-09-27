# frozen_string_literal: true

# Repo wiki page or folder (WikiNode). `id` is the sort_id used in page URLs;
# `parent_id` is 0 for top-level nodes. The `detail` trait adds the Markdown
# content (read from git) and the cached creator / last editor.
class WikiPageSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :parent_id, :name, :sort_order, :last_updated_at, :created_at, :updated_at
  attribute(:type)    { |n| n.file? ? 'file' : 'directory' }
  attribute(:path)    { |n| n.git_path }
  attribute(:extname) { |n| n.extname.presence }
  attribute(:html_url) do |n|
    repo = n.wiki_space&.repo
    repo && repo_html_url(repo, "/wiki/pages/#{n.id}")
  end

  trait :detail do
    attribute(:content) { |n| n.file? ? n.content : nil }
    one :creator, resource: UserSerializer
    one :editor,  resource: UserSerializer
  end
end
