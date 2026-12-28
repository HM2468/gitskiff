# frozen_string_literal: true

# Standalone policy checks; no application boot or database writes.
return if defined?(Rails.application) && Rails.application

# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require 'digest'
require_relative '../../../app/lib/seeder/demo_ticket_descriptions'
require_relative '../../../app/lib/seeder/demo_ticket_data'

class DemoTicketDataTest < Minitest::Test
  Person = Struct.new(:id, :username)
  Sprint = Struct.new(:id)

  def setup
    @users = Seeder::DemoTicketData::USERNAMES.each_with_index.to_h do |name, index|
      [ name, Person.new(index + 1, name) ]
    end
    @data = Seeder::DemoTicketData.allocate
    @data.instance_variable_set(:@users, @users)
    @titles = Seeder::DemoTicketDescriptions::DETAILS.keys
    @sprint = Sprint.new(42)
  end

  def test_eleven_owners_are_balanced_and_also_the_authors
    owners = @titles.map do |title|
      attrs = @data.attributes(title:, phase: 'progressing', sprint: @sprint)
      assert_equal attrs[:author].id, attrs[:assignee_id]
      assert_same attrs[:author], attrs[:updated_by]
      assert attrs[:skip_notify]
      attrs[:author].username
    end
    assert_equal({ 'demo-alice' => 3, 'demo-bob' => 3, 'demo-carol' => 3, 'demo-dave' => 2 }, owners.tally)
  end

  def test_collaborators_are_other_human_members_and_reruns_are_stable
    sizes = @titles.map do |title|
      owner = @data.attributes(title:, phase: 'not_started', sprint: @sprint)[:assignee_id]
      ids = @data.collaborators_for(title)
      assert_includes [ 1, 2 ], ids.size
      assert_equal ids.uniq, ids
      refute_includes ids, owner
      assert_empty ids - @users.values.map(&:id)
      assert_equal ids, @data.collaborators_for(title)
      ids.size
    end
    assert_equal [ 1, 2 ], sizes.uniq.sort
  end

  def test_todo_tickets_are_in_backlog_and_other_phases_are_in_sprint
    @titles.each do |title|
      assert_nil @data.attributes(title:, phase: 'not_started', sprint: @sprint)[:sprint_id]
      %w[progressing resolved rejected].each do |phase|
        assert_equal 42, @data.attributes(title:, phase:, sprint: @sprint)[:sprint_id]
      end
    end
  end

  def test_unknown_titles_are_not_silently_reassigned
    assert_raises(RuntimeError) { @data.attributes(title: 'A real user ticket', phase: 'not_started', sprint: @sprint) }
    assert_raises(RuntimeError) { @data.collaborators_for('A real user ticket') }
  end
end
