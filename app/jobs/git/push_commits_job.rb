# frozen_string_literal: true

class Git::PushCommitsJob < ApplicationJob
  queue_as :post_receive

  def perform(receipt_id)
    receipt = GitPushReceipt.find(receipt_id)
    repo = receipt.subject
    tips = receipt.user_updates.map { |u| u['newrev'] }.reject { |oid| GitObject.blank_ref?(oid) }.uniq
    return if tips.empty?
    receipt.commits_since_baseline(repo.repository.raw_repository, tips).each_slice(200) do |commits|
      ids = commits.map(&:id).uniq
      Git::ProcessCommitMessagesJob.perform_now(repo.id, GitObject::BLANK_SHA, tips.first, nil, ids)
      signed = GitObject::Commit.shas_with_signatures(repo.repository, ids)
      Gpg::CreateSignatureJob.perform_now(signed, repo.id, 'commit') if signed.any?
    end
  end
end
