if defined?(Unicorn)
  ## --- Start of unicorn worker killer code ---
  require 'unicorn/worker_killer'

  max_request_min =  1024*100
  max_request_max =  1024*200
  # Max requests per worker
  use Unicorn::WorkerKiller::MaxRequests, max_request_min, max_request_max, false

  oom_min = (1024**3)
  oom_max = (1024+256) * (1024**2)
  # Max memory size (RSS) per worker
  use Unicorn::WorkerKiller::Oom, oom_min, oom_max, 16, false
  ## --- End of unicorn worker killer code ---
end


# This file is used by Rack-based servers to start the application.
require ::File.expand_path('../config/environment',  __FILE__)

# begin
#   require 'unicorn/oob_gc'
# rescue LoadError, NameError
# end
#
# GC_FREQUENCY = 40
# GC.disable # Don't run GC during requests
# begin
#   use Unicorn::OobGC, GC_FREQUENCY # Only GC once every GC_FREQUENCY requests
# rescue NameError
# end

map ENV['RAILS_RELATIVE_URL_ROOT'] || "/" do
  run Gitskiff::Application
end
