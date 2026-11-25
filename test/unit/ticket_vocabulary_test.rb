# frozen_string_literal: true

require 'minitest/autorun'
require 'yaml'

class TicketVocabularyTest < Minitest::Test
  def test_phase_and_state_labels_do_not_overlap
    Dir[File.expand_path('../../config/locales/{en,zh-CN}.yml', __dir__)].each do |path|
      locale, catalog = YAML.load_file(path).first
      phases = normalized(catalog.fetch('ticket_phases'))
      states = normalized(catalog.fetch('ticket_states'))
      assert_empty phases & states, "#{locale} uses the same label for a state and a phase"
    end
  end

  private

  def normalized(labels)
    labels.values.map { |label| label.strip.downcase }
  end
end
