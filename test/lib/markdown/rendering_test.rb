# frozen_string_literal: true

# Standalone renderer checks: no application boot, dotenv, database or migrations.
# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require 'active_support/all'
require 'commonmarker'
require 'nokogiri'
require 'rouge'
require 'sanitize'
require 'yaml'
# references.rb builds its ticket pattern from the shared ident definitions
require_relative '../../../lib/gitskiff/regex'

%w[text_nodes autolink code_blocks media front_matter repo_links references external_links sanitizer renderer].each do |name|
  require_relative "../../../app/lib/markdown/#{name}"
end

class MarkdownRenderingTest < Minitest::Test
  def test_mermaid_source_is_preserved_in_every_document_pipeline
    source = "flowchart LR\n  A[\"<b>literal</b> & </code>\"] --> B\n"
    %i[file document note].each do |pipeline|
      html = Markdown::Renderer.public_send(pipeline, "```MeRmAiD\n#{source}```\n")
      doc = Nokogiri::HTML5.fragment(html)
      pre = doc.at_css('pre.markdown-mermaid-source')
      refute_nil pre, pipeline
      assert_equal source, pre.at_css('code').text, pipeline
      assert_empty pre.css('b, script, svg'), pipeline
      assert_empty doc.css('.highlight'), pipeline
    end
  end

  def test_code_highlighting_and_plain_code_still_work
    html = Markdown::Renderer.document("```ruby\nputs 'hello'\n```\n\n```\nplain <text>\n```\n")
    doc = Nokogiri::HTML5.fragment(html)
    assert_equal 2, doc.css('.markdown-code-block').length
    refute_empty doc.css('.highlight span')
    assert_includes doc.text, 'plain <text>'
    assert_empty doc.css('.markdown-mermaid-source')
  end

  # A ticket reference is the bare ident (no "#"), not glued to a word, path
  # or dash; a number alone ("#12") names no ticket
  def test_ticket_references_are_bare_idents
    pattern = Gitskiff::Regex::MARKDOWN_REFERENCE
    assert_equal 'ISSUE-12', 'see ISSUE-12 here'.match(pattern)[:ticket]
    assert_nil 'closes #12'.match(pattern)
    %w[#ISSUE-12 fix-ISSUE-12 ISSUE-12abc tickets/ISSUE-12].each { |text| assert_nil text.match(pattern), text }
    assert_equal 'mia', 'thanks @mia'.match(pattern)[:user]
    assert_equal '3', 'replaces !3'.match(pattern)[:pull]
  end

  def test_raw_html_cannot_enable_controllers_or_inject_svg
    html = Markdown::Renderer.document(<<~MD)
      <pre class="markdown-mermaid-source" data-controller="evil" onclick="alert(1)"><code>flowchart LR
      A --&gt; B</code></pre>
      <svg onload="alert(1)"><script>alert(1)</script></svg>
    MD
    doc = Nokogiri::HTML5.fragment(html)
    assert_empty doc.css('[data-controller], [onclick], [onload], svg, script')
    assert_includes doc.text, 'A --> B'
  end

  def test_repository_diagrams_keep_their_original_source
    %w[architecture design/cicd_design].each do |name|
      text = File.read(File.expand_path("../../../docs/#{name}.md", __dir__))
      sources = text.scan(/^```mermaid\n(.*?)^```/m).flatten
      refute_empty sources, name
      sources.each do |source|
        html = Markdown::Renderer.file("```mermaid\n#{source}```\n")
        assert_equal source, Nokogiri::HTML5.fragment(html).at_css('pre code').text, name
      end
    end
  end

  def test_single_line_messages_do_not_activate_diagrams
    html = Markdown::Renderer.single_line("```mermaid\nflowchart LR\nA --> B\n```")
    assert_empty Nokogiri::HTML5.fragment(html).css('pre, svg, .markdown-mermaid-source')
  end
end
