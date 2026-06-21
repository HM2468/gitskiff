# frozen_string_literal: true

# Inlined from codeowner_parser gem (vendored to remove git dependency).
# Original gem had ~70 lines; vendored here to remove the git dependency.

module Gitskiff
  module CodeOwners
    module Parser
      class Rule
        attr_reader :owner

        def initialize(rule_string, line_num = nil)
          @rule_path, *@owner = rule_string.split(/\s+/)
          @line_num = line_num
        end

        def applies?(path)
          match?(@rule_path, path)
        end

        def to_hash
          {
            owners:     owner,
            rule_regex: @rule_path.to_s,
            line_num:   @line_num
          }
        end

        private

        def match?(pattern, file)
          pattern = normalize_pattern(pattern)
          flags   = match_flags_for(pattern)
          ::File.fnmatch(pattern, file, flags)
        end

        def normalize_pattern(pattern)
          pattern += '**' if pattern.end_with?(::File::SEPARATOR)
          pattern = '**/' + pattern unless pattern.start_with?(::File::SEPARATOR)
          pattern
        end

        def match_flags_for(pattern)
          return ::File::FNM_PATHNAME if pattern.end_with?(::File::SEPARATOR + '*')
          0
        end
      end

      class File
        def initialize(file_string)
          raise ArgumentError, 'CODEOWNER file cannot be nil' if file_string.nil?

          @rules = parse_rules(file_string).reverse
        end

        def owner_describe(path)
          rule = @rules.find { |r| r.applies?(path) }
          rule&.to_hash
        end

        private

        def parse_rules(file_string)
          line_num = 0
          file_string.split("\n").each_with_object([]) do |line, memo|
            line_num += 1
            line, = line.split('#')
            line = (line || '').strip
            next if line.empty?

            memo << Rule.new(line, line_num)
          end
        end
      end
    end
  end
end
