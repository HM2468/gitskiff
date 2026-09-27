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
  end
end
