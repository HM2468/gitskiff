# frozen_string_literal: true

# Single source of truth for pagination sizes, shared by controllers and
# services. Never define ad-hoc per-page constants or hardcode page sizes —
# include this module and pick the size that fits the content density.
module PageSizes
  DEFAULT_PAGE = 1     # first page — the fallback when :page is absent/invalid

  PAGE_SIZE_XS  = 3    # teaser lists (previews, "recent N" blocks)
  PAGE_SIZE_SM  = 5    # compact lists (releases, milestones, heavy rows like diffs)
  PAGE_SIZE_MD  = 10   # medium-density lists (events, dashboard feeds)
  PAGE_SIZE_ML  = 15   # roomy row lists (team members)
  PAGE_SIZE_LG  = 20   # standard tables (tags, branches, wiki history)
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
end
