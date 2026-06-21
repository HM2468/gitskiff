# == Gitskiff Path Adapter
#
# Provide a magic_path method to convert path to real path
#
module Gitskiff
  module PathAdapter
    def magic_path(path)
      path = path.gsub(/^\/*/, '')
      return path if path.split('/')[0].try(:length).to_i < 2
      File.join(path[0, 2], path)
    end
  end
end
