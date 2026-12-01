# frozen_string_literal: true

class RepoPathValidator < AbstractPathValidator
  extend Gitskiff::EncodingHelper

  def self.path_regex
    Gitskiff::Regex::FULL_REPO_PATH
  end

  def self.format_regex
    Gitskiff::Regex::REPO_PATH_FORMAT
  end

  def self.format_error_message
    Gitskiff::PathRegex::REPO_PATH_FORMAT_MESSAGE
  end
end
