# frozen_string_literal: true

# Mixin for list services that need page / per_page pagination support.
# Reads from the service's @params hash (expected to have :page and :per_page keys).
# Includes PageSizes, so PAGE_SIZE_* constants are directly available.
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
  include PageSizes

  DEFAULT_PER_PAGE = PAGE_SIZE_LG
  MAX_PER_PAGE     = PAGE_SIZE_MAX

  def page
    [ params[:page].to_i, DEFAULT_PAGE ].max
  end

  def per_page
    clamp_per_page(params[:per_page], default: DEFAULT_PER_PAGE)
  end
end
