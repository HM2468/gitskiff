# frozen_string_literal: true

module Repos
  class GitignoreOptionsService
    class << self
      def call
        root = Gitskiff.config.gitskiff.gitignore_path
        Dir.glob(File.join(root, '{,Global/}*.gitignore'))
           .map { |path| File.basename(path, '.gitignore') }
           .uniq
           .sort
      rescue Errno::ENOENT
        []
      end
    end
  end
end
