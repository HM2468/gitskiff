# frozen_string_literal: true

# The lists behind the personal namespace's My resources rail tile
# (shared/_namespace_sidebar): one tile for all three, switched by the user mid
# bar navigation (users/home/resources_nav). The keys are the Users::HomeController
# action names, in navigation order; the first is where the tile links.
module UserResources
  TABS = %w[repos pull_requests tickets].freeze
end
