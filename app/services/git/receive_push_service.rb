# frozen_string_literal: true

module Git
  class ReceivePushService
    def self.prepare!(body, subject)
      raise ArgumentError, 'Missing push ID' if body['push_id'].blank?
      receipt = GitPushReceipt.find_or_initialize_by(push_id: body['push_id'])
      if receipt.persisted?
        raise ArgumentError, 'Push repository mismatch' if receipt.gl_repository != body['gl_repository']
        return
      end

      repository = GitObject::Repository.new(subject.storages, subject.disk_path, subject.gl_repository)
      descriptor = repository.gitaly_repository
      descriptor.git_object_directory = ''
      descriptor.git_alternate_object_directories = Google::Protobuf::RepeatedField.new(:string)
      request = Gitaly::ListRefsRequest.new(repository: descriptor, patterns: ['refs/'])
      refs = GitalyClient.call(subject.storages, :ref_service, :list_refs, request, timeout: GitalyClient.medium_timeout)
      baseline = refs.flat_map { |response| response.references.map(&:target) }.uniq
      receipt.assign_attributes(gl_repository: body.fetch('gl_repository'), baseline_oids: baseline)
      receipt.save!
    end

    def self.call(body)
      GitPushReceipt.parse_changes(body.fetch('changes'))
      raise ArgumentError, 'Missing push ID' if body['push_id'].blank?
      receipt = GitPushReceipt.find_or_create_by!(push_id: body['push_id']) do |record|
        record.gl_repository = body.fetch('gl_repository')
        # Missing the pre-write snapshot is an explicit error for the new
        # protocol, never a fallback that silently invents commit history.
        record.raw_changes = body.fetch('changes')
        record.identifier = body.fetch('identifier')
        record.last_error = 'Missing pre-receive snapshot'
        record.status = 'missing_pre_receive'
      end
      receipt.with_lock do
        raise ArgumentError, 'Push repository mismatch' if receipt.gl_repository != body['gl_repository']
        raise ArgumentError, 'Missing pre-receive snapshot' if receipt.status == 'missing_pre_receive'
        if receipt.status == 'prepared'
          receipt.update!(identifier: body.fetch('identifier'), raw_changes: body.fetch('changes'), status: 'pending', metadata: {
            'protocol' => body['protocol'], 'remote_ip' => body['remote_ip'],
            'storage_name' => body['storage_name'], 'push_options' => body['push_options'] || [],
            'activities_limit' => SystemSetting.get(:limits, :push_event_activities_limit),
            'hooks_limit' => SystemSetting.get(:limits, :push_event_hooks_limit)
          })
        elsif receipt.raw_changes != body['changes'] || receipt.identifier != body['identifier']
          raise ArgumentError, 'Push ID reused with different changes'
        end
      end
      receipt.enqueue! unless receipt.processed_at
      receipt
    end
  end
end
