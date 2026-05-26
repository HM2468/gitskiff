ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'

Dir[File.join(__dir__, 'support', '**', '*.rb')].each { |f| require f }

class ActiveSupport::TestCase
  self.use_transactional_tests = false

  include ReleaseTestHelpers
end
