# frozen_string_literal: true

module GpgKeys
  class CreateService
    attr_accessor :user, :params

    def initialize(user, params = {})
      @user, @params = user, params
      @ip_address = @params.delete(:ip_address) # TODO
    end

    def execute
      user.gpg_keys.create(params)
    end
  end
end
