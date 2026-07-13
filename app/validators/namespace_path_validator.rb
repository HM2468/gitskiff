# frozen_string_literal: true

class NamespacePathValidator < AbstractPathValidator
  extend Gitskiff::EncodingHelper

  def self.path_regex
    Gitskiff::PathRegex.full_namespace_path_regex
  end

  def self.format_regex
    Gitskiff::PathRegex.namespace_format_regex
  end

  def self.format_error_message
    Gitskiff::PathRegex.namespace_format_message
  end
end
