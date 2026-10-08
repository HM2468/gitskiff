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

      # The regex is unanchored; the whole name must match, not a substring
      ref_name.match?(/\A#{Gitskiff::Regex.git_reference_regex}\z/)
    end
  end
end
