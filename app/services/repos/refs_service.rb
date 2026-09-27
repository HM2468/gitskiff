# frozen_string_literal: true

module Repos
  # Branch or tag names with their latest commit date and title, for ref
  # pickers.
  #
  # Usage:
  #   result = Repos::RefsService.new(repo, current_user, type: 'tags', q: 'v1').call
  #   result.payload # => { type:, default_branch:, refs: [{ name:, committed_date:, message: }] }
  class RefsService < Service::RepoBase
    TYPES = %w[branches tags].freeze

    def call
      type = params[:type].to_s.presence_in(TYPES) || 'branches'
      refs = type == 'tags' ? tags : branches

      success(payload: {
        type:,
        default_branch: repo.default_branch,
        refs:           refs.map { |ref| serialize_ref(ref) }
      })
    end

    private

    def query
      params[:q].to_s.strip
    end

    def tags
      tags = repository.tags
      return tags if query.blank?

      q = query.downcase
      tags.select { |t| t.name.downcase.include?(q) }
    end

    def branches
      Repos::Branches::ListService.new(repo, current_user).call(
        scope:    'all',
        search:   query.presence,
        page:     DEFAULT_PAGE,
        per_page: PAGE_SIZE_MAX
      ).payload[:branches]
    end

    def serialize_ref(ref)
      commit = ref.dereferenced_target
      {
        name:           ref.name,
        committed_date: commit&.committed_date,
        message:        commit&.safe_message&.lines&.first&.strip
      }
    end
  end
end
