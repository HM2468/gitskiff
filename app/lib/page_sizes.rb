# frozen_string_literal: true

# Single source of truth for pagination sizes, shared by controllers and
# services. Never define ad-hoc per-page constants or hardcode page sizes —
# include this module and pick the size that fits the content density. The one
# exception is the diff pages' batch, the git_diff_limit.files_per_page setting.
module PageSizes
  DEFAULT_PAGE = 1     # first page — the fallback when :page is absent/invalid

  PAGE_SIZE_XS  = 3    # teaser lists (previews, "recent N" blocks)
  PAGE_SIZE_SM  = 5    # compact lists (releases, milestones)
  PAGE_SIZE_MD  = 10   # medium-density lists (events, dashboard feeds)
  PAGE_SIZE_ML  = 15   # roomy row lists (team members)
  PAGE_SIZE_LG  = 20   # standard tables (tags, branches)
  PAGE_SIZE_XL  = 50   # large datasets (commits, contributors, search results)
  PAGE_SIZE_MAX = 100  # hard per-page ceiling (API / bulk endpoints)

  # Clamp an untrusted per-page value into [1, PAGE_SIZE_MAX].
  # Falls back to `default` when the value is absent or invalid.
  # Available as an instance method everywhere PageSizes is included
  # (ApplicationController, Service::Base) and as PageSizes.clamp_per_page
  # for plain classes.
  def clamp_per_page(raw, default: PAGE_SIZE_LG)
    requested = raw.to_i
    return default if requested <= 0

    [ requested, PAGE_SIZE_MAX ].min
  end
  module_function :clamp_per_page
  public :clamp_per_page

  # The one-based page number of a raw request value: absent, zero or
  # negative → DEFAULT_PAGE (Pageable#page, ApplicationController#page_param
  # and the API controllers, which do not inherit it, all read through this).
  def page_number(raw)
    [ raw.to_i, DEFAULT_PAGE ].max
  end
  module_function :page_number
  public :page_number
end
