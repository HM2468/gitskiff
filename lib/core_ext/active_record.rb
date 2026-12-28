# frozen_string_literal: true

# Patches available on all ActiveRecord model instances.
ActiveSupport.on_load(:active_record) do
  # Returns true when this record was just persisted (previous_changes includes 'id').
  def new_persisted?
    previous_changes&.has_key?('id')
  end

  # Returns raw attribute values; used by Pundit policies for identity comparison.
  def initialize_attributes
    @attributes.send(:attributes).send(:values)
  end
end
