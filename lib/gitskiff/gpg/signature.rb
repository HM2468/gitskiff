# frozen_string_literal: true

module Gitskiff
  module Gpg
    class Signature
      def signature_text
        return @signature_text if defined?(@signature_text)

        @signature_text = (@signature_data.is_a?(Array) && @signature_data[0]) || nil
      end

      def signed_text
        return @signed_text if defined?(@signed_text)

        @signed_text = (@signature_data.is_a?(Array) && @signature_data[1]) || nil
      end

      def has_signature?
        !!(signature_text && signed_text)
      end

      def signature
        not_implemented
      end

      def update_signature!(cached_signature)
        using_keychain do |gpg_key|
          cached_signature.update!(attributes(gpg_key))
          @signature = cached_signature
        end
      end

      protected

      def using_keychain
        # first we need to get the keyid from the signature to query the gpg
        # key belonging to the keyid.
        # This way we can add the key to the temporary keychain and extract
        # the proper signature.
        # NOTE: the invoked method is #fingerprint but it's only returning
        # 16 characters (the format used by keyid) instead of 40.
        Gitskiff::Gpg.using_tmp_keychain do
          fingerprint = verified_signature&.fingerprint

          break unless fingerprint

          gpg_key = find_gpg_key(fingerprint[-16..-1])

          if gpg_key
            Gitskiff::Gpg::CurrentKeyChain.add(gpg_key.key)
            remove_instance_variable '@verified_signature' if defined?(@verified_signature)
          end

          yield gpg_key
        end
      end

      def verified_signature
        return @verified_signature if defined?(@verified_signature)
        @verified_signature = gpgme_signature
      end

      def gpgme_signature
        GPGME::Crypto.new.verify(signature_text, signed_text:) do |verified_signature|
          # Return the first signature for now
          break verified_signature
        end
      rescue GPGME::Error
        nil
      end

      def create_cached_signature
        using_keychain do |gpg_key|
          attributes = attributes(gpg_key)
          GpgSignature.safe_create(attributes)
        end
      end

      def attributes(gpg_key)
        user_infos = user_infos(gpg_key)
        verification_status = verification_status(gpg_key)

        {
          commit_sha: @object.sha,
          repo: @repo || @object.try(:repo),
          gpg_key:,
          gpg_key_primary_keyid: (gpg_key&.keyid || verified_signature&.fingerprint)[-16..-1],
          gpg_key_user_name: user_infos[:name],
          gpg_key_user_email: user_infos[:email],
          verification_status:
        }
      end

      def verification_status(gpg_key)
        return :unknown_key unless gpg_key
        return :unverified_key unless gpg_key.verified?
        return :unverified unless verified_signature.try(:valid?)

        if gpg_key.verified_and_belongs_to_email?(@object.committer_email)
          :verified
        elsif gpg_key.user.all_emails.include?(@object.committer_email)
          :unverified_email
        else
          :different_user
        end
      end

      def user_infos(gpg_key)
        return {} unless gpg_key

        gpg_key.verified_user_infos.try(:first) || gpg_key.user_infos.try(:first) || {}
      end

      def find_gpg_key(keyid)
        GpgKey.find_by_primary_keyid(keyid) || GpgKeySubkey.find_by_keyid(keyid)
      end
    end
  end
end
