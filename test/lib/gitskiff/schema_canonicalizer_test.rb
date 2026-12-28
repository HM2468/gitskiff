# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../../lib/gitskiff/schema_canonicalizer'

class GitskiffSchemaCanonicalizerTest < Minitest::Test
  def test_rewrites_the_migrated_check_constraint_form
    migrated = "s::text = ANY (ARRAY['x'::character varying, 'y''z'::character varying]::text[])"

    assert_equal "s::text = ANY (ARRAY['x'::character varying::text, 'y''z'::character varying::text])",
                 Gitskiff::SchemaCanonicalizer.call(migrated)
  end

  def test_rewrites_the_migrated_index_predicate_form
    migrated = "((s)::text = ANY ((ARRAY['x'::character varying, 'y'::character varying])::text[]))"

    assert_equal "((s)::text = ANY (ARRAY[('x'::character varying)::text, ('y'::character varying)::text]))",
                 Gitskiff::SchemaCanonicalizer.call(migrated)
  end

  def test_leaves_the_committed_schema_unchanged
    schema = File.read(File.expand_path('../../../db/schema.rb', __dir__))

    assert_equal schema, Gitskiff::SchemaCanonicalizer.call(schema)
  end
end
