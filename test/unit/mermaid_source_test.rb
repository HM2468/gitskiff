# frozen_string_literal: true

require 'minitest/autorun'
require 'json'
require 'open3'

# Which diagram sources the browser renderer accepts
# (app/javascript/lib/mermaid_renderer.js, run by Node): everyday syntax must
# render, anything that would fetch a resource must not. A diagram that was
# wrongly refused belongs in ACCEPTED.
class MermaidSourceTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  RENDERER = File.join(ROOT, 'app/javascript/lib/mermaid_renderer.js')

  ACCEPTED = {
    'class definitions' => "graph LR;\n  A-->b0;\n  b0:::branch-->B;\n  classDef branch fill:#f96;\n  classDef tag fill:yellow;",
    'inline class definition' => "graph LR; A-->B; classDef x fill:#f9f,stroke:#333,stroke-width:4px; class A x",
    'node and link styles' => "flowchart LR\n  A-->B\n  style A fill:#bbf,stroke-dasharray: 5 5\n  linkStyle 0 stroke:red",
    'URL text in labels' => "flowchart LR\n  A[https://example.com/x] --> B[\"// comment\"]\n  B --> C[URL (signed)]",
    'click link' => "flowchart LR\n  A-->B\n  click A \"https://example.com\"",
    'backslash in a label' => "flowchart LR\n  A[\"C:\\temp\\n\"] --> B",
    'directive' => "%%{init: {'theme': 'forest'}}%%\nflowchart LR\n  A-->B",
    'front matter' => "---\ntitle: Release\n---\nflowchart LR\n  A-->B",
    'words like icon and image' => "flowchart LR\n  A[Favicon: new] --> B[image: built]"
  }.freeze

  REFUSED = {
    'CSS url' => "graph LR\n  A\n  style A fill:url(https://evil.test/x)",
    'escaped CSS url' => "graph LR\n  A\n  classDef x fill:u\\72l(//evil.test/x)",
    'CSS breaking out of its rule' => "graph LR\n  A\n  classDef x fill:red}body{display:none",
    'CSS after a semicolon' => "graph LR; A; style A background:image-set(\"//evil.test/x\" 1x)",
    'HTML image' => "flowchart LR\n  A[\"<img src=https://evil.test/x>\"]",
    'Markdown image' => "flowchart LR\n  A[\"`![x](https://evil.test/x)`\"]",
    'image shape' => "flowchart LR\n  A@{ img: \"https://evil.test/x\" }",
    'actor properties' => "sequenceDiagram\n  participant A\n  properties A: {\"icon\": \"https://evil.test/x\"}"
  }.freeze

  def setup
    skip 'node is not installed' unless system('node', '--version', out: File::NULL, err: File::NULL)
  end

  def test_accepts_everyday_diagrams_and_every_one_in_the_documentation
    documented = Dir[File.join(ROOT, '{*.md,docs/**/*.md}')].flat_map do |file|
      File.read(file).scan(/^```mermaid\n(.*?)^```/m).flatten.map.with_index { |source, i| [ "#{file} ##{i + 1}", source ] }
    end.to_h
    refused = verdicts(ACCEPTED.merge(documented)).reject { |_, verdict| verdict == 'ok' }

    assert_empty refused
  end

  def test_refuses_sources_that_would_fetch_a_resource
    allowed = verdicts(REFUSED).select { |_, verdict| verdict == 'ok' }

    assert_empty allowed
  end

  private

  # { name => "ok" or the DiagramError reason }
  def verdicts(sources)
    script = <<~JS
      import { readFileSync } from "node:fs"
      const code = readFileSync(#{RENDERER.to_json}, "utf8")
      const { prepareSource } = await import("data:text/javascript," + encodeURIComponent(code))
      const sources = JSON.parse(readFileSync(0, "utf8"))
      const verdict = source => { try { prepareSource(source); return "ok" } catch (e) { return e.reason || String(e) } }
      console.log(JSON.stringify(Object.fromEntries(Object.entries(sources).map(([k, v]) => [k, verdict(v)]))))
    JS
    out, err, status = Open3.capture3('node', '--input-type=module', '-e', script, stdin_data: JSON.generate(sources))
    assert status.success?, err

    JSON.parse(out)
  end
end
