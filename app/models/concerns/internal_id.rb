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

  if self == PullRequest
    alias_method :source_set_iid, :set_iid

    def set_iid
      old_iid = self.iid if old_iid.is_a?(Integer)

      source_set_iid

      return unless old_iid
      return if old_iid == self.iid

      self.errors.add(:base, 'An unexpected error occurred. Please try again later!')

      nil
    end
  end
end
