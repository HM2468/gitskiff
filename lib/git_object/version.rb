# frozen_string_literal: true

module GitObject
  module Version
    def self.git_version
      Gitskiff::VersionInfo.parse(Gitaly::Server.all.first.git_binary_version)
    end
  end
end
