# frozen_string_literal: true

# Mixin for list services that need page / per_page pagination support.
# Reads from the service's @params hash (expected to have :page and :per_page keys).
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
  DEFAULT_PAGE     = 1
  DEFAULT_PER_PAGE = 20
  MAX_PER_PAGE     = 100

  def page
    [ params[:page].to_i, DEFAULT_PAGE ].max
  end

  def per_page
    requested = params[:per_page].to_i
    return DEFAULT_PER_PAGE if requested <= 0
    [ requested, MAX_PER_PAGE ].min
  end
end
