# frozen_string_literal: true

module GitObject
  module RefValidator
    extend self
    # Validates a given name against the git reference specification
    #
    # Returns true for a valid reference name, false otherwise
    def validate(ref_name)
      return false if ref_name.blank?
      not_allowed_prefixes = %w[refs/heads/ refs/remotes/ -]
      return false if ref_name.start_with?(*not_allowed_prefixes)
      return false if ref_name == 'HEAD'

      Gitskiff::Regex.git_reference_regex.match?(ref_name)
    end
  end
end
