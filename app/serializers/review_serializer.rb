# frozen_string_literal: true

# One submitted review (PrReview; reviews are appended, never rewritten).
# `superseded`: a later verdict of the same author replaced this one — needs
# params[:latest_verdict_ids] (PrReview.latest_verdict_ids). `dismissed_by`:
# who withdrew the author's verdict (dismissed rows only).
class ReviewSerializer
  include Alba::Resource

  attributes :id, :state, :review_head_sha
  attribute(:superseded) do |r|
    PrReview::VERDICT_STATES.include?(r.state) && !params.fetch(:latest_verdict_ids, []).include?(r.id)
  end
  attribute(:submitted_at) { |r| r.created_at }
  one :author, key: :user, resource: UserSerializer
  attribute(:dismissed_by) { |r| r.state_dismissed? ? UserSerializer.represent(r.dismissed_by) : nil }
end
