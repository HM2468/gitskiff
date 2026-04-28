# encoding: utf-8

class FileValidator < ActiveModel::EachValidator
  include ActionView::Helpers::NumberHelper

  def validate_each(record, attribute, value)
    if value.file.try(:size).to_i > options[:size].to_i
      record.errors.add(attribute, "You cannot upload a file greater than #{number_to_human_size(options[:size])}")
    end
  end
end
