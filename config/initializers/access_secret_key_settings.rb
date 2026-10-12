# frozen_string_literal: true

# config/access_secret_key.yml, keyed by app_key. AccessSecretKey.create!
# rewrites the file at runtime and calls reload!.
module AccessSecretKeySettings
  class << self
    def source
      Rails.root.join('config/access_secret_key.yml').to_s
    end

    def [](app_key)
      store[app_key]
    end

    def reload!
      @store = nil
    end

    private

    def store
      @store ||= ConfigOptions.load(:access_secret_key)
    end
  end
end
