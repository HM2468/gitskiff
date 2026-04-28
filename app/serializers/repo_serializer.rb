# frozen_string_literal: true

class RepoSerializer
  include Alba::Resource

  attributes :id, :name, :description, :forks_count, :stars_count,
             :created_at, :updated_at, :last_push_at

  attribute(:path)       { |o| o.path_with_namespace }
  attribute(:full_path)  { |o| "/#{o.path_with_namespace}" }
  attribute(:private)    { |o| o.visibility_private? }
  attribute(:fork)       { |o| o.fork? }

  attribute :namespace do |o|
    ns = o.namespace
    next nil unless ns

    { id: ns.id, name: ns.human_name, path: ns.path }
  end
end
