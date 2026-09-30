# frozen_string_literal: true

# Bundles the split OpenAPI sources under docs/api_<version>/ into one
# document:
#   openapi.yaml                  root (info, security, tags, components)
#   components/parameters.yaml    map of parameter name  => parameter
#   components/responses.yaml     map of response name   => response
#   components/schemas/*.yaml     map of schema name     => schema
#   paths/*.yaml                  map of path            => path item
# Every $ref is document-internal (#/components/...), so bundling is a plain
# merge and no ref resolution is needed. Duplicate keys raise.
class OpenapiDocument
  ROOT = Rails.root.join('docs')

  class DuplicateKey < StandardError; end

  class << self
    def source_dir(version) = ROOT.join("api_#{version}")

    # Cached per version and invalidated by source mtime
    def fetch(version)
      @cache ||= {}
      stamp = source_stamp(version)
      cached = @cache[version]
      return cached[:doc] if cached && cached[:stamp] == stamp

      doc = build(version)
      @cache[version] = { stamp:, doc: }
      doc
    end

    def build(version)
      dir  = source_dir(version)
      doc  = load_yaml(dir.join('openapi.yaml'))
      comp = doc['components'] ||= {}

      merge_into(comp, 'parameters', dir.join('components/parameters.yaml'))
      merge_into(comp, 'responses',  dir.join('components/responses.yaml'))
      Dir[dir.join('components/schemas/*.yaml')].sort.each { |f| merge_into(comp, 'schemas', f) }

      doc['paths'] ||= {}
      Dir[dir.join('paths/*.yaml')].sort.each { |f| merge_into(doc, 'paths', f) }
      doc
    end

    def source_stamp(version)
      files = Dir[source_dir(version).join('**/*.yaml')]
      [ files.size, files.map { |f| File.mtime(f).to_f }.max ]
    end

    private

    def merge_into(target, key, file)
      return unless File.exist?(file)

      section = target[key] ||= {}
      load_yaml(file).each do |name, value|
        raise DuplicateKey, "#{key}.#{name} defined twice (#{file})" if section.key?(name)

        section[name] = value
      end
    end

    def load_yaml(file)
      YAML.safe_load_file(file, permitted_classes: [], aliases: false) || {}
    end
  end
end
