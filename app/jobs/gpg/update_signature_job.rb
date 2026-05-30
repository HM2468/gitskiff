# frozen_string_literal: true

class Gpg::UpdateSignatureJob < ApplicationJob
  queue_as :invalid_gpg_signature_update
  sidekiq_options retry: false

  def perform(gpg_key_id)
    gpg_key = GpgKey.find_by(id: gpg_key_id)
    return unless gpg_key

    Gitskiff::Gpg::InvalidGpgSignatureUpdater.new(gpg_key).run
  end
end
