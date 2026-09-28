# frozen_string_literal: true

class RepoSerializer
  include Alba::Resource
  include SerializerHelpers

  attributes :id, :name, :description, :created_at, :updated_at, :last_push_at

  attribute(:path)       { |o| o.path_with_namespace }
  attribute(:full_path)  { |o| "/#{o.path_with_namespace}" }
  attribute(:private)    { |o| o.visibility_private? }
  attribute(:html_url)   { |o| repo_html_url(o) }

  attribute :namespace do |o|
    ns = o.namespace
    next nil unless ns

    { id: ns.id, kind: ns.kind, name: ns.display_name, path: ns.path }
  end
end
