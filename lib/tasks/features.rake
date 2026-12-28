# frozen_string_literal: true

namespace :features do
  desc 'Check docs/testing/features.md against the test files, the test plan and the API v2 operations'
  task check: :environment do
    require Rails.root.join('test/integration_plan').to_s

    doc = Rails.root.join('docs/testing/features.md').read
    errors = []

    named = doc.scan(%r{test/[\w/]+_test\.rb}).uniq
    named.reject { |path| Rails.root.join(path).exist? }.each do |path|
      errors << "#{path} is named but does not exist"
    end

    IntegrationPlan.files.map { |file| "test/#{file}" }.reject { |path| named.include?(path) }.each do |path|
      errors << "#{path} is in test/integration_plan.rb but not in docs/testing/features.md"
    end

    operation_ids = OpenapiDocument.build('v2')['paths'].values.flat_map do |operations|
      operations.values.filter_map { |op| op['operationId'] if op.is_a?(Hash) }
    end
    operation_ids.reject { |id| doc.match?(/`#{Regexp.escape(id)}`/) }.each do |id|
      errors << "API v2 operation #{id} is not in docs/testing/features.md"
    end

    puts "test files=#{named.size} planned=#{IntegrationPlan.files.size} operations=#{operation_ids.size}"
    abort errors.map { |e| "  - #{e}" }.unshift('features.md check failed:').join("\n") if errors.any?

    puts 'features.md check OK'
  end
end
