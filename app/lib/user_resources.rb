# frozen_string_literal: true

# The lists behind the personal namespace's My resources rail tile
# (shared/_namespace_sidebar): one tile for all four, switched by the user mid
# bar navigation (user_home/resources_nav). The keys are the UserHomeController
# action names, in navigation order; the first is where the tile links.
module UserResources
  TABS = %w[repos pull_requests tickets teams].freeze
end
