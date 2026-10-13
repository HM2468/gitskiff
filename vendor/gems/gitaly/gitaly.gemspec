# coding: utf-8
prefix = './'
$LOAD_PATH.unshift(File.expand_path(File.join(prefix), __dir__))
require 'gitaly/version'

Gem::Specification.new do |spec|
  spec.name          = "gitaly"
  spec.version       = Gitaly::VERSION
  spec.authors       = ["Jacob Vosmaer"]
  spec.email         = ["jacob@gitlab.com"]

  spec.summary       = %q{Auto-generated gRPC client for gitaly}
  spec.description   = %q{Auto-generated gRPC client for gitaly.}
  spec.homepage      = "https://gitkiff.com/gitlab/gitaly"
  spec.license       = "MIT"

  # Bundler evaluates this on every boot; a glob instead of `git ls-files`
  # keeps git out of the rails image
  spec.files         = Dir.chdir(__dir__) { Dir.glob('**/*.rb') }
  spec.require_paths = [prefix]

  spec.add_dependency "grpc", "~> 1.0"
end
