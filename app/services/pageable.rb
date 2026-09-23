# frozen_string_literal: true

# Mixin for list services that need page / per_page pagination support.
# Reads from the service's @params hash (expected to have :page and :per_page keys).
#
# Also the single source of truth for the standard pagination sizes shared by
# controllers (via ApplicationController::PAGE_SIZE_*) and services.
#
# Usage:
#   class Repos::ListService < Service::Base
#     include Pageable
#
#     def call
#       ServiceResponse.success(payload: {
#         records: scope.page(page).per(per_page),
#         total:   scope.count
#       })
#     end
#   end
module Pageable
  # Standard pagination sizes — pick the one that fits the content density.
  PAGE_SIZE_XS  = 3    # teaser lists (previews, "recent N" blocks)
  PAGE_SIZE_SM  = 5    # compact lists (releases, milestones, heavy rows like diffs)
  PAGE_SIZE_MD  = 10   # medium-density lists (events, dashboard feeds)
  PAGE_SIZE_LG  = 20   # standard tables (tags, branches, wiki history)
  PAGE_SIZE_XL  = 50   # large datasets (commits, contributors, search results)
  PAGE_SIZE_MAX = 100  # hard per-page ceiling (API / bulk endpoints)

  DEFAULT_PAGE     = 1
  DEFAULT_PER_PAGE = PAGE_SIZE_LG
  MAX_PER_PAGE     = PAGE_SIZE_MAX

  def page
    [ params[:page].to_i, DEFAULT_PAGE ].max
  end

  def per_page
    requested = params[:per_page].to_i
    return DEFAULT_PER_PAGE if requested <= 0
    [ requested, MAX_PER_PAGE ].min
  end
end
