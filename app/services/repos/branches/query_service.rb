# frozen_string_literal: true

module Repos
  module Branches
    class QueryService < RefsQueryService
      def execute(pagination: false)
        if pagination && names.blank? && search.blank?
          repository.branches_with_pagination_sort(sort, pagination_params)
        else
          branches = repository.branches_sorted_by(sort)
          branches = by_search(branches)
          by_names(branches)
        end
      end

      def fetch_branches_by_state
        all_branches = repository.branches_sorted_by_default_and(sort)
        all_branches = by_search(all_branches) if search.present?
        grouped = all_branches.group_by(&:state)
        { 'all' => all_branches, 'active' => grouped[:active].to_a, 'stale' => grouped[:stale].to_a }
      end

      private

      def names
        @params[:names].presence
      end

      def per_page
        @params[:per_page].presence.to_i
      end

      def page_token
        "#{GitObject::BRANCH_REF_PREFIX}#{@params[:page_token]}" if @params[:page_token]
      end

      def pagination_params
        { limit: per_page, page_token: }
      end

      def by_names(branches)
        return branches unless names

        branch_names = names.to_set
        branches.select { |branch| branch_names.include?(branch.name) }
      end
    end
  end
end
