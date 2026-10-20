# frozen_string_literal: true

# File blame (Repos::BlameService payload): the distinct commits once, and
# consecutive line ranges pointing at them by id.
class RepoBlameSerializer
  include Alba::Resource

  attributes :ref, :path
  attribute(:commit_id) { |b| b[:commit].id }

  # One serializer for the whole list, so CommitSerializer resolves each
  # author email once
  attribute(:commits) { |b| CommitSerializer.new(b[:commits], params:).to_h }

  attribute :ranges do |b|
    b[:groups].map do |group|
      {
        start_line: group[:start_line],
        end_line:   group[:start_line] + group[:lines].size - 1,
        commit_id:  group[:commit].id,
        lines:      group[:lines]
      }
    end
  end
end
