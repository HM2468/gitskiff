# frozen_string_literal: true

require_relative '../integration_plan'

# Deterministic execution order (see docs/testing/integration_test_plan.md §7).
# Minitest shuffles both the test classes and the cases of each class; here
#   - classes run in the order of their files in test/integration_plan.rb
#     (classes of one file in definition order), and a class whose file is
#     not planned aborts the run;
#   - the cases of a class run in the order they are defined in the file;
#   - a case may depend on an earlier case of its class:
#
#       def test_create_pull = ...
#
#       depends_on :test_create_pull
#       def test_merge_pull = ...   # skipped unless test_create_pull passed
#
# Cases build on the data earlier cases left (no cleanup within a run), so
# the order is part of the suite, not an accident of the seed.
module TestOrdering
  TEST_ROOT = File.expand_path('..', __dir__)

  module_function

  def ordered_suites(runnables)
    suites = runnables.reject { |suite| suite.runnable_methods.empty? }
    unplanned = suites.reject { |suite| IntegrationPlan.position(file_of(suite)) }
    if unplanned.any?
      abort "Test classes missing from test/integration_plan.rb:\n" +
            unplanned.map { |suite| "  #{suite} (#{file_of(suite) || 'unknown file'})" }.join("\n")
    end

    suites.each_with_index.sort_by { |suite, index| [ IntegrationPlan.position(file_of(suite)), index ] }.map(&:first)
  end

  # The defining file relative to test/, nil for anonymous classes
  def file_of(suite)
    path = suite.name && Object.const_source_location(suite.name)&.first
    path&.delete_prefix("#{TEST_ROOT}/")
  end

  # Prepended to Minitest's singleton: replaces the shuffled suite order
  module Suites
    def run_all_suites(reporter, options)
      TestOrdering.ordered_suites(Minitest::Runnable.runnables).map { |suite| suite.run_suite(reporter, options) }
    end
  end

  # Extended into ActiveSupport::TestCase: definition order and depends_on
  module ClassMethods
    def method_added(name)
      super
      return unless name.start_with?('test_')

      test_definition_order << name.to_s
      test_dependencies[name.to_s] = @pending_test_dependencies if @pending_test_dependencies
      @pending_test_dependencies = nil
    end

    # Declares the predecessors of the next case; they must be defined above it
    def depends_on(*names)
      names = names.map(&:to_s)
      undefined = names - test_definition_order
      raise ArgumentError, "#{self}: depends_on #{undefined.join(', ')}, not defined above" if undefined.any?

      (@pending_test_dependencies ||= []).concat(names)
    end

    def runnable_methods
      methods = methods_matching(/\Atest_/)
      defined = ancestors.reverse.flat_map { |klass| klass.instance_variable_get(:@test_definition_order) || [] }
      ordered = defined.uniq & methods
      ordered + (methods - ordered).sort
    end

    def test_definition_order = @test_definition_order ||= []
    def test_dependencies = @test_dependencies ||= {}

    # case name => passed?, for the cases of this class that ran in this process
    def test_outcomes = @test_outcomes ||= {}
  end

  # Included into ActiveSupport::TestCase. SetupAndTeardown is prepended
  # there, so this before_setup runs ahead of the setup callbacks: a case
  # with an unmet dependency skips before building any fixture.
  module InstanceMethods
    def before_setup
      super
      unmet = self.class.test_dependencies.fetch(name, []).reject { |dep| self.class.test_outcomes[dep] }
      skip "depends on #{unmet.join(', ')}, which did not pass in this run" if unmet.any?
    end

    def after_teardown
      super
      self.class.test_outcomes[name] = passed?
    end
  end
end

Minitest.singleton_class.prepend(TestOrdering::Suites)
ActiveSupport::TestCase.extend(TestOrdering::ClassMethods)
ActiveSupport::TestCase.include(TestOrdering::InstanceMethods)
