# frozen_string_literal: true

module GitObject
  module WrapsGitalyErrors
    def wrapped_gitaly_errors(&block)
      yield block
    rescue GRPC::NotFound => e
      raise GitObject::Repository::NoRepository, e
    rescue GRPC::InvalidArgument => e
      raise ArgumentError, e
    rescue GRPC::DeadlineExceeded => e
      raise GitObject::CommandTimedOut, e
    rescue GRPC::BadStatus => e
      raise GitObject::CommandError, e
    end
  end
end
