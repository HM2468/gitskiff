# frozen_string_literal: true

require 'test_helper'

class Markdown::SanitizerTest < ActiveSupport::TestCase
  RENDERS = %i[file document note].freeze

  def fragment(html)
    Nokogiri::HTML5.fragment(html)
  end

  def test_task_lists_render_read_only_checkboxes
    RENDERS.each do |render|
      boxes = fragment(Markdown::Renderer.public_send(render, "- [ ] todo\n- [x] done\n")).css('li > input[type=checkbox]')

      assert_equal 2, boxes.size, render
      assert boxes.all? { |b| b.key?('disabled') }, render
      assert_equal [ false, true ], boxes.map { |b| b.key?('checked') }, render
    end
  end

  def test_raw_inputs_are_restricted
    html = Markdown::Renderer.note(
      '<input type="checkbox" name="a" onclick="x()" checked> a <input type="hidden" value="1"><input type="text">'
    )
    inputs = fragment(html).css('input')

    assert_equal 1, inputs.size
    assert_equal %w[checked disabled type], inputs.first.attribute_nodes.map(&:name).sort
  end

  def test_scripts_handlers_and_unsafe_urls_are_removed
    html = Markdown::Renderer.note(<<~MD)
      <img src=x onerror=alert(1)> <a href="javascript:alert(1)">j</a> <a href="data:text/html,x">d</a>
      <video src="javascript:alert(1)"></video> <script>alert(1)</script>
    MD
    doc = fragment(html)

    assert_empty doc.css('script')
    assert doc.xpath('.//@*').none? { |attr| attr.name.start_with?('on') }
    assert doc.css('a[href], video[src]').none? { |node| (node['href'] || node['src']).match?(/\A(javascript|data):/i) }
  end

  def test_image_height_is_the_only_style
    html = Markdown::Renderer.file(<<~MD)
      <img src="a.svg" height="72" style="position: fixed">

      <img src="b.svg" height="50%">

      <div style="height: 900px">x</div>
    MD
    sized, relative = fragment(html).css('img')

    assert_match(/\Aheight: 72px;?\z/, sized['style'])
    assert_nil relative['style']
    assert_nil fragment(html).at_css('div')['style']
  end

  def test_only_renderer_classes_survive
    node = fragment(Markdown::Renderer.note('<div class="fixed inset-0 highlight">x</div>')).at_css('div')

    assert_equal 'highlight', node['class']
  end

  def test_commit_messages_are_plain_text
    html = Markdown::Renderer.single_line("Fix <img src=x onerror=alert(1)> see https://example.com/a.\n* item")

    assert_empty fragment(html).css('img, ul')
    assert_includes html, '<a href="https://example.com/a"'
  end

  def test_front_matter_values_are_escaped
    html = Markdown::Renderer.file("---\ntitle: <img src=x onerror=alert(1)>\n---\n# Body\n")

    assert_empty fragment(html).css('img')
    assert_equal 'title', fragment(html).at_css('th').text
  end
end
