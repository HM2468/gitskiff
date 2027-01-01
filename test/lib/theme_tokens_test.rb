# frozen_string_literal: true

require 'minitest/autorun'

# Every color theme declares its tone, defines the ramp steps that tone needs
# and keeps its text readable (docs/coding_rules/themes.md "Color ramp"). Reads
# the CSS tokens directly, so it needs neither Rails nor a browser.
class ThemeTokensTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  MODULES = File.join(ROOT, 'app/assets/tailwind/modules')
  DEFAULT_THEME = 'gray_white'

  # The Tailwind palette entries the tokens point at
  TAILWIND = {
    '--color-gray-600' => '#4a5565',
    '--color-gray-800' => '#1e2939',
    '--color-gray-900' => '#101828',
    '--color-red-400' => '#ff6467'
  }.freeze

  def self.blocks(file)
    css = File.read(File.join(MODULES, file)).gsub(%r{/\*.*?\*/}m, '')
    css.scan(/([^{};]+)\{([^{}]*)\}/).map do |selector, body|
      [ selector.strip, body.scan(/(--[\w-]+)\s*:\s*([^;]+);/).to_h { |name, value| [ name, value.strip ] } ]
    end
  end

  THEMES = File.read(File.join(ROOT, 'app/services/users/theme_service.rb'))[/AVAILABLE_THEMES = %w\[([^\]]+)\]/, 1].split
  ROOT_TOKENS = blocks('tokens.css').select { |selector, _| selector == ':root' || selector == '@theme static' }
                                    .map(&:last).reduce(TAILWIND, :merge)
  # Blocks that set tokens on <html> itself, not on a surface inside it
  THEME_BLOCKS = blocks('themes.css').select { |selector, _| selector.match?(/\Ahtml(\[data-theme="\w+"\]|:is\([^)]*\))\z/) }

  def test_every_theme_declares_its_tone_and_ramp
    THEMES.each do |theme|
      own = theme == DEFAULT_THEME ? ROOT_TOKENS : own_tokens(theme)
      assert_includes %w[light dark], own['--theme-tone'], "#{theme}: --theme-tone"
      steps = %w[100 200 300 400]
      steps += %w[600 600-accent] if own['--theme-tone'] == 'dark'
      steps.each { |step| assert own.key?("--theme-#{step}"), "#{theme}: --theme-#{step} is missing" }
      next unless own['--theme-tone'] == 'dark'

      assert_equal 'var(--theme-600)', own['--app-sidebar-bg'], "#{theme}: not in the dark tone's selector list"
    end
  end

  def test_text_contrast_of_every_theme
    failures = THEMES.flat_map do |theme|
      pairs(theme).filter_map do |label, ink, ground|
        ratio = contrast(ink, ground)
        "#{theme}: #{label} is #{ratio.round(2)}:1" if ratio < 4.5
      end
    end
    assert_empty failures, failures.join("\n")
  end

  private

  def own_tokens(theme)
    THEME_BLOCKS.select { |selector, _| selector.include?(%([data-theme="#{theme}"])) }.map(&:last).reduce({}, :merge)
  end

  # [ label, ink, ground ] as opaque [ r, g, b ] colors
  def pairs(theme)
    values = ROOT_TOKENS.merge(own_tokens(theme))
    color = ->(name, over = [ 255, 255, 255 ]) { composite(parse(values.fetch(name), values), over) }
    pair = lambda do |ink, ground|
      under = color.call(ground)
      [ "#{ink} on #{ground}", color.call(ink, under), under ]
    end
    list = [
      pair.call('--theme-500-fg', '--theme-500'),
      pair.call('--color-gray-900', '--theme-300'),
      pair.call('--color-gray-600', '--theme-300'),
      pair.call('--color-gray-600', '--theme-400'),
      pair.call('--app-header-fg', '--app-header-bg'),
      pair.call('--app-header-fg-muted', '--app-header-bg'),
      pair.call('--app-header-selected-fg', '--app-header-selected-bg'),
      pair.call('--app-flyout-menu-fg', '--app-flyout-menu-bg'),
      pair.call('--app-flyout-menu-fg-muted', '--app-flyout-menu-bg'),
      pair.call('--app-flyout-menu-danger', '--app-flyout-menu-bg'),
      pair.call('--app-rail-fg', '--app-sidebar-bg')
    ]
    # The rail's glass states are translucent: lay them over the rail first
    sidebar = color.call('--app-sidebar-bg')
    %w[hover selected].each do |state|
      ground = color.call("--app-rail-#{state}-bg", sidebar)
      list << [ "rail #{state} ink", color.call("--app-rail-#{state}-fg", ground), ground ]
    end
    list
  end

  # [ r, g, b, alpha ] of a token value
  def parse(value, values)
    case value
    when /\Avar\((--[\w-]+)\)\z/ then parse(values.fetch(Regexp.last_match(1)), values)
    when /\A#(\h{6})\z/ then Regexp.last_match(1).scan(/../).map(&:hex) + [ 1.0 ]
    when %r{\Argb\((\d+) (\d+) (\d+) / ([\d.]+)\)\z} then Regexp.last_match.captures.map(&:to_f)
    when /\Acolor-mix\(in srgb, (.+) (\d+)%, (.+)\)\z/
      first, share, second = Regexp.last_match.captures
      weight = share.to_f / 100
      parse(first, values).zip(parse(second, values)).map { |a, b| (a * weight) + (b * (1 - weight)) }
    else
      flunk "unreadable color: #{value}"
    end
  end

  def composite((red, green, blue, alpha), over)
    [ red, green, blue ].zip(over).map { |top, bottom| (top * alpha) + (bottom * (1 - alpha)) }
  end

  def contrast(first, second)
    light, dark = [ luminance(first), luminance(second) ].sort.reverse
    (light + 0.05) / (dark + 0.05)
  end

  def luminance(rgb)
    red, green, blue = rgb.map do |channel|
      c = channel / 255.0
      c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4
    end
    (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
  end
end
