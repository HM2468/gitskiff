# frozen_string_literal: true

module InternalId
  extend ActiveSupport::Concern

  included do
    validate :set_iid, on: :create
  end

  def to_param
    self.respond_to?(:ident) ? ident : iid.to_s
  end

  def set_iid
    return if self.repo.blank?

    max_iid = self.repo.send(self.class.name.tableize).maximum(:iid)
    self.iid = max_iid.to_i + 1

    nil
  end

end
