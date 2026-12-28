# frozen_string_literal: true

module Dispatcher
  # Wraps a NotifyDelivery and replaces payload['presentation'] with a
  # locale-specific version without persisting the change to the database.
  class LocalizedDelivery < SimpleDelegator
    def initialize(delivery, localized_presentation)
      super(delivery)
      @localized_presentation = localized_presentation
    end

    def payload
      super.merge('presentation' => @localized_presentation)
    end
  end
end
