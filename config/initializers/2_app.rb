module Gitskiff
  # Images have no .git directory, so the build passes the commit in via ENV
  REVISION = ENV['GITSKIFF_REVISION'].presence || `git log --pretty=format:'%h' -n 1 2>/dev/null`

  def self.config
    Settings
  end
end
