# frozen_string_literal: true

class NamespacePathValidator < AbstractPathValidator
  extend Gitskiff::EncodingHelper

  def self.path_regex
    Gitskiff::NamespaceRegex.full_namespace_path_regex
  end

  def self.format_regex
    Gitskiff::NamespaceRegex.namespace_format_regex
  end

  def self.format_error_message
    Gitskiff::NamespaceRegex.namespace_format_message
  end
end
