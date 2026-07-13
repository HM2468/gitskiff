# frozen_string_literal: true

class RepoPathValidator < AbstractPathValidator
  extend Gitskiff::EncodingHelper

  def self.path_regex
    Gitskiff::PathRegex.full_repo_path_regex
  end

  def self.format_regex
    Gitskiff::PathRegex.repo_path_format_regex
  end

  def self.format_error_message
    Gitskiff::PathRegex.repo_path_format_message
  end
end
