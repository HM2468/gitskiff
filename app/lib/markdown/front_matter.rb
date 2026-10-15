# frozen_string_literal: true

module Markdown
  # YAML front matter at the top of a repository file ("---" ... "---"): a
  # mapping is shown as a table, anything else that YAML can't read as a
  # mapping as a code block. Values are escaped here, the Sanitizer still runs.
  module FrontMatter
    extend self

    PATTERN = /\A---[ \t]*\n(?<yaml>.*?)\n---[ \t]*(?:\n|\z)/m

    # [html to put before the rendered body (or nil), Markdown body]
    def extract(text)
      match = PATTERN.match(text)
      return [ nil, text ] unless match

      body = match.post_match
      case (data = parse(match[:yaml]))
      when Hash   then [ table(data), body ]
      when String then [ nil, text ] # plain text between two rules, not front matter
      else [ nil, "````yaml\n#{match[:yaml]}\n````\n\n#{body}" ]
      end
    end

    private

    def parse(yaml)
      YAML.safe_load(yaml, permitted_classes: [ Date, Time ])
    rescue Psych::Exception
      nil
    end

    def table(hash)
      head = hash.keys.map { |key| "<th>#{ERB::Util.h(key)}</th>" }.join
      "<table><thead><tr>#{head}</tr></thead>#{row(hash.values)}</table>"
    end

    def row(values)
      cells = values.map do |value|
        content = case value
                  when Hash  then table(value)
                  when Array then "<table>#{row(value)}</table>"
                  else ERB::Util.h(value.to_s)
                  end
        "<td>#{content}</td>"
      end
      "<tbody><tr>#{cells.join}</tr></tbody>"
    end
  end
end
