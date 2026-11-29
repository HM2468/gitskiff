# frozen_string_literal: true

# An assigned reviewer of a pull request (PrReviewer). `verdict` is computed
# (PrReviewable#review_verdicts, passed in as params[:verdicts]): approved /
# changes_requested, or null while the reviewer has no counting verdict.
class ReviewerSerializer
  include Alba::Resource

  attributes :id
  attribute(:code_owner) { |r| r.code_owner? }
  attribute(:verdict)    { |r| params.fetch(:verdicts, {})[r.user_id] }
  one :user, resource: UserSerializer
end
