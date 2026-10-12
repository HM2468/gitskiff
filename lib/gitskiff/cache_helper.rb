module Gitskiff
  module CacheHelper
    extend self
    BLANK_FLAG = ''

    def cache_blank(key, expires_in: 1.hours, blank_data: nil)
      result = Rails.cache.read(key, raw: true)
      return blank_data if result == BLANK_FLAG

      data = yield
      if data.blank?
        Rails.cache.write(key, BLANK_FLAG, raw: true, expires_in:)
        return blank_data
      end
      data
    end

    def cache_model_by_ids(key, model, expires_in: 1.day, blank_data: [], tries: 2)
      ids = Rails.cache.fetch(key, expires_in:) { yield }
      return blank_data if ids.blank?

      attempt = 0
      begin
        model.find(ids)
      rescue ::ActiveRecord::RecordNotFound
        Rails.cache.delete(key)
        (attempt += 1) < tries ? retry : raise
      end
    rescue ::ActiveRecord::RecordNotFound => e
      msg = "#{self.class.name}.#{__method__}: #{e.message}, key: #{key}"
      # use sentry here
      blank_data
    end
  end
end
