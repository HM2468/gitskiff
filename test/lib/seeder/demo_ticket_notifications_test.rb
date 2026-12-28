# frozen_string_literal: true

return if defined?(Rails.application) && Rails.application

# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require_relative '../../../app/services/event_bus/registry'
require_relative '../../../app/services/event_bus/recipients/base'
require_relative '../../../app/services/event_bus/preferences/filter'
require_relative '../../../app/lib/seeder/demo_ticket_notifications'

# Database and dispatch boundaries are replaced; no application boot or writes.
class NotifyDelivery
  def self.find_or_create_by!(**); end
end
module Dispatcher
  class DeliveryJob
    def self.perform_now(_id); end
  end
end

class DemoTicketNotificationsTest < Minitest::Test
  Reference = Struct.new(:klass) do
    def constantize = klass
  end
  Event = Struct.new(:id, :repo_id, :status) do
    def completed? = status == :completed
    def processing! = self.status = :processing
    def completed! = self.status = :completed
    def failed! = self.status = :failed
    def event_key = 'comment.created'
  end
  Row = Struct.new(:id, :attributes, :pending) do
    def assign_attributes(**values) = self.attributes = values
    def pending? = pending
    def failed? = false
  end
  Serializer = Class.new do
    def initialize(_event); end
    def call = { 'event' => 'comment.created', 'subject' => { 'target_type' => 'Ticket' } }
  end
  Resolver = Class.new do
    def initialize(_event); end
    def call = [ [ Struct.new(:id).new(1), 'mentioned' ] ]
  end

  def setup
    @fanout = Seeder::DemoTicketNotifications::DatabaseOnlyFanout.new
    @event = Event.new(12, nil, :pending)
    @definition = { available_channels: %w[database email webhook],
                    serializer: Reference.new(Serializer), resolver: Reference.new(Resolver) }
    @rows = {}
    @dispatches = []
  end

  def with_boundaries(enabled: true)
    rows = @rows
    dispatches = @dispatches
    finder = lambda do |idempotency_key:, &block|
      rows[idempotency_key] ||= Row.new(rows.size + 1, nil, true).tap { |row| block.call(row) }
    end
    dispatcher = lambda do |id|
      row = rows.values.find { |entry| entry.id == id }
      dispatches << row.attributes[:channel]
      row.pending = false
    end
    with_method(EventBus::Registry, :fetch!, @definition) do
      with_method(EventBus::Preferences::Filter, :enabled?, enabled) do
        with_method(NotifyDelivery, :find_or_create_by!, finder) do
          with_method(Dispatcher::DeliveryJob, :perform_now, dispatcher) { yield }
        end
      end
    end
  end

  def with_method(target, name, value)
    original = target.method(name)
    replacement = value.respond_to?(:call) ? value : ->(*, **) { value }
    target.define_singleton_method(name, replacement)
    yield
  ensure
    target.define_singleton_method(name, original)
  end

  def test_only_database_is_created_even_when_normal_event_supports_outbound_channels
    with_boundaries { @fanout.call(@event) }
    assert_equal [ 'database' ], @dispatches
    assert_equal [ '12-database-user-1' ], @rows.keys
    row = @rows.values.first
    assert row.attributes[:inbox_mention]
    assert row.attributes[:inbox_direct]
    assert @event.completed?
  end

  def test_retry_does_not_duplicate_or_redeliver_existing_inbox_rows
    with_boundaries do
      @fanout.call(@event)
      @event.status = :failed
      @fanout.call(@event)
      @fanout.call(@event)
    end
    assert_equal 1, @rows.size
    assert_equal [ 'database' ], @dispatches
  end

  def test_notification_preferences_are_preserved
    with_boundaries(enabled: false) { @fanout.call(@event) }
    assert_empty @rows
    assert_empty @dispatches
    assert @event.completed?
  end

  def test_repo_comment_webhook_event_is_completed_without_external_delivery
    @definition = { available_channels: [ 'webhook' ] }
    with_boundaries { @fanout.call(@event) }
    assert_empty @rows
    assert_empty @dispatches
    assert @event.completed?
  end
end
