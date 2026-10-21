# frozen_string_literal: true

require 'test_helper'
require 'open3'

# GPG commit signatures end to end: commits signed with a throwaway key are
# pushed with a real git client, the post-receive push service enqueues
# Gpg::CreateSignatureJob (inline in the suites) and the cached
# GpgSignatures::Commit rows carry the verification state. Adding a key or
# confirming an email re-checks the cached rows (Gpg::UpdateSignatureJob);
# removing a key revokes them. Pushes with a git client, so the file runs in
# the git lane.
class GpgSignatureJobsTest < IntegrationTests::TestCase
  def owner = @owner ||= IntegrationTests::Fixtures.create_user('itest-gpg')
  def keys_path = "/#{owner.username}/settings/keys"

  def setup_repo(path)
    IntegrationTests::Fixtures.create_repo(owner, path:, user: owner)
  end

  # GnuPG derives its agent socket path from GNUPGHOME; keep it short (see
  # test/integration/accounts/keys_test.rb)
  def gnupg_home
    @gnupg_home ||= Dir.mktmpdir('gpg-', ENV.fetch('TMPDIR', Dir.tmpdir))
  end

  def teardown
    if @gnupg_home
      Open3.capture2e({ 'GNUPGHOME' => @gnupg_home }, 'gpgconf', '--kill', 'gpg-agent')
      FileUtils.rm_rf(@gnupg_home)
    end
    super
  end

  def gpg!(*args)
    out, err, status = Open3.capture3({ 'GNUPGHOME' => gnupg_home }, 'gpg', '--batch', '--no-tty',
                                      '--pinentry-mode', 'loopback', '--passphrase', '', *args)
    assert status.success?, "gpg #{args.first} failed: #{err}"
    out
  end

  # A passphrase-less signing key for email; returns [fingerprint, armored public key]
  def generate_key(email)
    gpg!('--quick-generate-key', "#{owner.name} <#{email}>", 'ed25519', 'sign', '0')
    fingerprint = gpg!('--with-colons', '--list-keys', email).lines.find { |l| l.start_with?('fpr:') }.split(':')[9]
    [ fingerprint, gpg!('--armor', '--export', fingerprint) ]
  end

  # Commits files signed by fingerprint; committer_email defaults to the
  # working copy user's. Returns the new commit sha.
  def signed_commit(work, fingerprint, message:, files:, committer_email: work.user.email)
    files.each { |path, content| File.write(File.join(work.dir, path), content) }
    git!(work, 'add', '--all')
    result = run_git('-c', "user.name=#{work.user.name}", '-c', "user.email=#{committer_email}",
                     '-c', 'gpg.program=gpg', '-c', "user.signingkey=#{fingerprint}",
                     'commit', '--quiet', '--gpg-sign', '--message', message,
                     chdir: work.dir, env: { 'GNUPGHOME' => gnupg_home })
    assert result.success?, "signed commit failed:\n#{result.output}"
    git!(work, 'rev-parse', 'HEAD').strip
  end

  def add_key_on_the_web(public_key)
    sign_in owner
    post keys_path, params: { kind: 'gpg', gpg_key: { key: public_key } }
    assert_response :redirect
    owner.gpg_keys.find_by!(key: public_key.strip)
  end

  def signature_for(sha) = GpgSignatures::Commit.find_by(commit_sha: sha)

  def test_push_caches_signatures_of_signed_commits_only
    repo = setup_repo('itest-gpg-push')
    fingerprint, public_key = generate_key(owner.email)
    key = add_key_on_the_web(public_key)

    work = git_clone(repo, user: owner)
    verified_sha = signed_commit(work, fingerprint, message: 'itest: signed', files: { 'a.md' => "a\n" })
    other_sha = signed_commit(work, fingerprint, message: 'itest: signed as someone else',
                                                 files: { 'b.md' => "b\n" }, committer_email: 'stranger@example.com')
    unsigned_sha = git_commit(work, message: 'itest: unsigned', files: { 'c.md' => "c\n" })
    git_push(work)

    verified = signature_for(verified_sha) or flunk('the push cached the signed commit')
    assert_equal [ 'verified', key.id, repo.id, owner.email, fingerprint[-16..] ],
                 [ verified.verification_status, verified.gpg_key_id, verified.repo_id,
                   verified.gpg_key_user_email, verified.gpg_key_primary_keyid ]

    other = signature_for(other_sha) or flunk('the push cached the second signed commit')
    assert_equal 'different_user', other.verification_status, 'the committer email belongs to nobody on the key'

    assert_nil signature_for(unsigned_sha), 'unsigned commits get no signature row'
  end

  def test_adding_the_key_verifies_cached_signatures_and_removing_it_revokes_them
    repo = setup_repo('itest-gpg-rekey')
    fingerprint, public_key = generate_key(owner.email)

    work = git_clone(repo, user: owner)
    sha = signed_commit(work, fingerprint, message: 'itest: signed before the key', files: { 'a.md' => "a\n" })
    git_push(work)

    unknown = signature_for(sha) or flunk('the push cached the signed commit')
    assert_equal [ 'unknown_key', nil, fingerprint[-16..] ],
                 [ unknown.verification_status, unknown.gpg_key_id, unknown.gpg_key_primary_keyid ]

    # GpgKey after_commit → Gpg::UpdateSignatureJob re-checks the cached row
    key = add_key_on_the_web(public_key)
    assert_equal [ 'verified', key.id ], [ unknown.reload.verification_status, unknown.gpg_key_id ]

    delete "#{keys_path}/#{key.id}", params: { kind: 'gpg' }
    assert_response :redirect
    refute GpgKey.exists?(key.id)
    assert_equal [ 'unknown_key', nil ], [ unknown.reload.verification_status, unknown.gpg_key_id ]
  end

  def test_confirming_the_key_email_verifies_cached_signatures
    repo = setup_repo('itest-gpg-email')
    second_email = "#{owner.username}-gpg@example.com"
    fingerprint, public_key = generate_key(second_email)
    key = add_key_on_the_web(public_key)
    refute key.verified?, 'the key email is not on the account yet'

    work = git_clone(repo, user: owner)
    sha = signed_commit(work, fingerprint, message: 'itest: signed with the second email',
                                           files: { 'a.md' => "a\n" }, committer_email: second_email)
    git_push(work)

    cached = signature_for(sha) or flunk('the push cached the signed commit')
    assert_equal [ 'unverified_key', key.id ], [ cached.verification_status, cached.gpg_key_id ]

    # Email after_commit → User#update_invalid_gpg_signatures → Gpg::UpdateSignatureJob
    email = owner.emails.create!(email: second_email, state: :pending)
    assert Email.unscoped.find(email.id).confirm!
    assert_equal 'verified', cached.reload.verification_status
  end
end
