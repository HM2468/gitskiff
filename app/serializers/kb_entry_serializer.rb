# frozen_string_literal: true

# Team knowledge base entry (folder / doc / attachment). The doc trait adds
# the Markdown body, read by the caller (params[:content]).
class KbEntrySerializer
  include Alba::Resource

  TYPES = { 'Folder' => 'folder', 'Document' => 'doc', 'AttachFile' => 'attachment' }.freeze

  attributes :id, :name
  attribute(:type) { |o| TYPES[o.entry_type] }
  # is_top is reserved for pinning: nothing writes it yet, it only stays in the API contract
  attributes :parent_id, :is_top

  attribute(:creator) do |o|
    creator = o.creator
    next unless creator

    {
      id: creator.id,
      username: creator.username,
      name: creator.name,
      avatar_url: creator.avatar_url,
      href: "/#{creator.username}"
    }
  end

  attributes :created_at, :updated_at

  trait :search do
    attribute(:headline) { |o| params[:search_results].fetch(o.id)[:headline] }
    attribute(:match) { |o| params[:search_results].fetch(o.id)[:match] }
    attribute(:entry_type) { |o| o.entry_type }
  end

  trait :doc do
    attribute(:content) { |_o| params[:content] }
    attribute(:lock_version) { |_o| params[:lock_version] }
  end
end
