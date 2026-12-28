# == Schema Information
#
# Table name: event_data(Activity event data)
#
#  id         :integer          not null, primary key
#  data       :text
#  created_at :datetime
#  updated_at :datetime
#  event_id   :integer
#
# Indexes
#
#  idx_event_data_event_id  (event_id)
#

class EventData < ActiveRecord::Base
  serialize :data, coder: YAML


  belongs_to :event
end
