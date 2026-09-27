# frozen_string_literal: true

# A reviewer's verdict on a pull request (PrReviewer with role reviewer).
# `submitted_at` is null while the verdict is still pending.
class ReviewSerializer
  include Alba::Resource

  attributes :id
  attribute(:result)       { |r| r.result }
  attribute(:submitted_at) { |r| r.result_pending? ? nil : r.updated_at }
  attribute(:created_at)   { |r| r.created_at }
  one :user, resource: UserSerializer
end
