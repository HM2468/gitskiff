module Repos
  module PushConfigs
    module Errors
      BaseError = Class.new(::StandardError)
      EmailSuffix = Class.new(BaseError)
      FileSizeLimit = Class.new(BaseError)
      MessageFormat = Class.new(BaseError)
    end
  end
end
