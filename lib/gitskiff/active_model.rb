# frozen_string_literal: true

module Gitskiff
  module ActiveModel
    def human_value_name(attribute)
      value = self.send(attribute)
      return nil if value.blank?

      value.to_s
    end

    # @see https://api.rubyonrails.org/classes/ActiveRecord/Persistence.html#method-i-previously_new_record-3F
    def new_persisted?
      previous_changes&.has_key?('id')
    end

    # @return Hash
    def initialize_attributes
      @attributes.send(:attributes).send(:values)
    end
  end
end
