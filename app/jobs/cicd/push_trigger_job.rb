# frozen_string_literal: true

class Cicd::PushTriggerJob < ApplicationJob
  queue_as :common

  def perform(receipt_id, update)
    receipt = GitPushReceipt.find(receipt_id)
    repo = receipt.subject
    push = Event.new(repo:, author: receipt.actor, action: Event::PUSHED,
      data: { ref: update['ref'], before: update['oldrev'], after: update['newrev'] })
    event = Struct.new(:id, :event_key, :subject, :actor, :metadata).new(
      "push-#{receipt.id}-#{update.fetch('index')}", 'repo.push_code', push, receipt.actor, {})
    Cicd::Trigger.call(event)
  end
end
