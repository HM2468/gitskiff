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
  def tag_signature_for(sha) = GpgSignatures::Tag.find_by(commit_sha: sha)

  # An annotated, GPG-signed tag on the current HEAD; returns the tag object's sha.
  def signed_tag(work, fingerprint, name, message: "itest tag #{name}")
    result = run_git('-c', "user.name=#{work.user.name}", '-c', "user.email=#{work.user.email}",
                     '-c', 'gpg.program=gpg', '-c', "user.signingkey=#{fingerprint}",
                     'tag', '--sign', name, '--message', message,
                     chdir: work.dir, env: { 'GNUPGHOME' => gnupg_home })
    assert result.success?, "signed tag failed:\n#{result.output}"
    git!(work, 'rev-parse', name).strip
  end

  # Rewrites a signed, not-yet-pushed commit: keeps the stale gpgsig block
  # but swaps in a different message, so the signed payload no longer
  # matches what the signature covers. Moves the current branch to the
  # tampered object and returns its sha.
  def tamper_signed_commit(work, original_sha, new_message)
    raw = git!(work, 'cat-file', 'commit', original_sha)
    headers, _, _old_message = raw.partition("\n\n")
    tampered = "#{headers}\n\n#{new_message}\n"
    out, err, status = Open3.capture3('git', '-C', work.dir, 'hash-object', '-t', 'commit', '-w', '--stdin',
                                      stdin_data: tampered)
    assert status.success?, "git hash-object failed:\n#{err}"
    new_sha = out.strip
    branch = git!(work, 'rev-parse', '--abbrev-ref', 'HEAD').strip
    git!(work, 'update-ref', "refs/heads/#{branch}", new_sha)
    new_sha
  end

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

  # --- tags -----------------------------------------------------------------------

  def test_push_caches_signatures_of_signed_tags_only
    repo = setup_repo('itest-gpg-tag')
    fingerprint, public_key = generate_key(owner.email)
    key = add_key_on_the_web(public_key)

    work = git_clone(repo, user: owner)
    # Tag a commit authored by owner (not the fixture's own README commit,
    # whose committer may not be owner), so the tag's target commit email
    # matches the GPG key's email.
    git_commit(work, message: 'itest: tag target', files: { 'tag-target.md' => "tag target\n" })
    signed_sha = signed_tag(work, fingerprint, 'itest-signed-tag')
    git_tag(work, 'itest-unsigned-tag')
    unsigned_sha = git!(work, 'rev-parse', 'itest-unsigned-tag').strip

    git_push(work, 'itest-signed-tag')
    git_push(work, 'itest-unsigned-tag')

    verified = tag_signature_for(signed_sha) or flunk('the push cached the signed tag')
    assert_equal [ 'verified', key.id, repo.id, owner.email, fingerprint[-16..] ],
                 [ verified.verification_status, verified.gpg_key_id, verified.repo_id,
                   verified.gpg_key_user_email, verified.gpg_key_primary_keyid ]

    assert_nil tag_signature_for(unsigned_sha), 'unsigned tags get no signature row'
  end

  # --- invalid signatures -----------------------------------------------------------

  def test_tampered_signature_is_cached_as_unverified
    repo = setup_repo('itest-gpg-invalid')
    fingerprint, public_key = generate_key(owner.email)
    key = add_key_on_the_web(public_key)

    work = git_clone(repo, user: owner)
    original_sha = signed_commit(work, fingerprint, message: 'itest: signed before tampering', files: { 'a.md' => "a\n" })
    tampered_sha = tamper_signed_commit(work, original_sha, 'itest: tampered after signing')
    refute_equal original_sha, tampered_sha, 'rewriting the commit changes its sha'
    git_push(work)

    tampered = signature_for(tampered_sha) or flunk('the push cached the tampered commit')
    assert_equal 'unverified', tampered.verification_status,
                 'the signature no longer matches the (changed) signed content'
    assert_nil signature_for(original_sha), 'the original, untampered commit was never pushed'
  end

  # --- MAX_SIGN_NUMBER --------------------------------------------------------------

  def test_max_sign_number_caps_how_many_commits_of_a_push_get_checked
    repo = setup_repo('itest-gpg-cap')
    fingerprint, public_key = generate_key(owner.email)
    add_key_on_the_web(public_key)

    work = git_clone(repo, user: owner)
    oldest_sha = signed_commit(work, fingerprint, message: 'itest: cap oldest', files: { 'a.md' => "a\n" })
    signed_commit(work, fingerprint, message: 'itest: cap middle', files: { 'b.md' => "b\n" })
    newest_sha = signed_commit(work, fingerprint, message: 'itest: cap newest', files: { 'c.md' => "c\n" })

    original = Git::PushService::MAX_SIGN_NUMBER
    Git::PushService.send(:remove_const, :MAX_SIGN_NUMBER)
    Git::PushService.const_set(:MAX_SIGN_NUMBER, 1)
    begin
      git_push(work)
    ensure
      Git::PushService.send(:remove_const, :MAX_SIGN_NUMBER)
      Git::PushService.const_set(:MAX_SIGN_NUMBER, original)
    end

    # With the cap lowered to 1, only one of the 3 pushed commits gets checked:
    # last_push_commits is newest-first, so take(1) keeps the most recent one.
    assert signature_for(newest_sha), 'the newest commit of the push is within the (lowered) cap'
    assert_nil signature_for(oldest_sha), 'earlier commits of the same push are beyond the (lowered) cap'
  end

  # --- subkeys ------------------------------------------------------------------------

  def test_signing_with_a_subkey_links_the_signature_to_the_subkey
    repo = setup_repo('itest-gpg-subkey')
    gpg!('--quick-generate-key', "#{owner.name} <#{owner.email}>", 'ed25519', 'cert', '0')
    primary_fpr = gpg!('--with-colons', '--list-keys', owner.email).lines
                    .find { |l| l.start_with?('fpr:') }.split(':')[9]
    gpg!('--quick-add-key', primary_fpr, 'ed25519', 'sign', '0')
    sub_fpr = gpg!('--with-colons', '--list-keys', owner.email).lines
                  .select { |l| l.start_with?('fpr:') }[1].split(':')[9]
    public_key = gpg!('--armor', '--export', primary_fpr)
    key = add_key_on_the_web(public_key)
    subkey = key.subkeys.find_by!(keyid: sub_fpr[-16..])

    work = git_clone(repo, user: owner)
    sha = signed_commit(work, sub_fpr, message: 'itest: signed by subkey', files: { 'a.md' => "a\n" })
    git_push(work)

    signature = signature_for(sha) or flunk('the push cached the subkey-signed commit')
    assert_equal [ 'verified', subkey.id, nil ],
                 [ signature.verification_status, signature.gpg_key_subkey_id, signature.gpg_key_id ]
  end
end
