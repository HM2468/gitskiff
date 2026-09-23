# frozen_string_literal: true

class Git::PostReceiveJob < ApplicationJob
  include WikiSync
  queue_as :post_receive
  sidekiq_options retry: 5

  def perform(repo_path, oldrev, newrev, ref, identifier, ip = nil, access_type = nil, batch_refs = nil, options = {})
    Rails.logger.info "[POST RECEIVE] repo_path: #{repo_path} | oldrev: #{oldrev} | newrev: #{newrev} | ref: #{ref} | identifier: #{identifier} | ip: #{ip} | access_type: #{access_type} | batch_refs: #{batch_refs} | options: #{options}"

    repo_path.gsub!(Gitskiff.config.gitskiff.repos_path.to_s, '')
    repo_path.gsub!(/\.git$/, '')
    repo_path.gsub!(/^\//, '')

    repo = Repo.find_with_namespace(repo_path)
    if repo.nil?
      wiki_repo_path = repo_path.gsub(/.wiki$/, '')
      repo = Repo.find_with_namespace(wiki_repo_path)
      sync_wiki_nodes(repo) if repo.present?
      return false
    end

    storage_name = options['storage_name']
    if storage_name.present?
      return unless repo.storage_name_primary?(storage_name:)
    end

    app_session = options['app_session']
    if app_session.present?
      # First job for this push claims the lock (SET NX under the redis
      # cache store); replayed duplicates see someone else's job_id and stop.
      lock_key = "push-event-#{repo.id}-#{app_session}-#{ref}"
      unless Rails.cache.write(lock_key, job_id, unless_exist: true, expires_in: 1.day)
        return if job_id != Rails.cache.read(lock_key)
      end
    end

    user = if identifier.blank?
             email = repo.repository.commit(newrev).author_email rescue nil
             User.find_by_email(email) if email

           elsif identifier =~ /\Auser-\d+\Z/
             user_id = identifier.gsub('user-', '')
             User.find_by_id(user_id)

           elsif identifier =~ /\Akey-\d+\Z/
             key_id = identifier.gsub('key-', '')
             Key.find_by(id: key_id).try(:user)
           end

    unless user
      GitalyClient::Logger.error("POST-RECEIVE: Triggered hook for non-existing user \"#{identifier} \"")
      return false
    end

    options = options.merge(ip:, access_type:)
    batch_refs = JSON.parse(batch_refs) rescue {} if batch_refs.present?
    options[:batch_refs] = batch_refs if batch_refs.present?
    begin
      Git::PushService.new.call(repo, user, oldrev, newrev, ref, options)
    rescue ActiveRecord::StatementInvalid => e
      GitalyClient::Logger.error("POST-RECEIVE: Git::PushService ActiveRecord::StatementInvalid \"#{e.message} \"")
      false
    end
  end
end
