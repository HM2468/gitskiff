# frozen_string_literal: true

require 'stringio'
require_relative 'regex'

module Gitskiff
  # PostgreSQL prints an `IN (...)` list on a varchar column in two ways,
  # depending on whether the database was built by migrations or loaded from
  # db/schema.rb. Every dump is rewritten to the loaded form, which is a fixed
  # point, so db/schema.rb does not change from one machine to another.
  module SchemaCanonicalizer
    # Prepended to ActiveRecord::SchemaDumper
    module Dumper
      def dump(stream)
        stream.print(SchemaCanonicalizer.call(super(StringIO.new).string))
        stream
      end
    end

    def self.call(schema)
      # Index predicates: (ARRAY[...])::text[]; check constraints: ARRAY[...]::text[]
      schema.gsub(Gitskiff::Regex::PG_GROUPED_VARCHAR_ARRAY) { "ARRAY[#{cast($1, '(%s)::text')}]" }
            .gsub(Gitskiff::Regex::PG_VARCHAR_ARRAY) { "ARRAY[#{cast($1, '%s::text')}]" }
    end

    def self.cast(list, template)
      list.scan(Gitskiff::Regex::PG_VARCHAR_LITERAL).map { |item| format(template, item) }.join(', ')
    end
    private_class_method :cast
  end
end
