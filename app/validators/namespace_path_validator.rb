# frozen_string_literal: true

class NamespacePathValidator < AbstractPathValidator
  extend Gitskiff::EncodingHelper

  def self.path_regex
    Gitskiff::Regex::FULL_NAMESPACE_PATH
  end

  def self.format_regex
    Gitskiff::Regex::NAMESPACE_FORMAT
  end

  def self.format_error_message
    Gitskiff::PathRegex::NAMESPACE_FORMAT_MESSAGE
  end
end
