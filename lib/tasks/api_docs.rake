# frozen_string_literal: true

namespace :api do
  namespace :docs do
    desc 'Bundle doc/openapi/v2 into tmp/openapi/v2.json'
    task bundle: :environment do
      out = Rails.root.join('tmp/openapi/v2.json')
      FileUtils.mkdir_p(out.dirname)
      File.write(out, JSON.pretty_generate(OpenapiDocument.build('v2')))
      puts "Wrote #{out}"
    end

    desc 'Check doc/openapi/<VERSION> (default v2) against routes, scopes and $refs'
    task check: :environment do
      checker = OpenapiDocument::Checker.new(ENV.fetch('VERSION', 'v2')).run
      puts checker.summary
      abort checker.errors.map { |e| "  - #{e}" }.unshift('OpenAPI check failed:').join("\n") unless checker.ok?

      puts 'OpenAPI check OK'
    end
  end
end
