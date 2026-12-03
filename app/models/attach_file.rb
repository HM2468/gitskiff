# == Schema Information
#
# Table name: attach_files(Attachments)
#
#  id               :integer          not null, primary key
#  attachable_type  :string
#  download_count   :integer
#  ext              :string
#  name             :string
#  remote_file_name :string           default("")
#  size             :integer
#  type             :string
#  url              :string
#  version          :string
#  created_at       :datetime
#  updated_at       :datetime
#  attachable_id    :integer
#  node_id          :integer          default(0), not null
#  repo_id          :integer          default(0)
#  team_id          :integer          default(0), not null
#  user_id          :integer
#
# Indexes
#
#  idx_attach_id_type  (attachable_id,attachable_type)
#  idx_attach_node_id  (node_id)
#  idx_attach_repo     (repo_id)
#  idx_attach_team     (team_id)
#

class AttachFile < ActiveRecord::Base
  include PunditCan
  include Downloadable
  attr_accessor :updated_by

  MAX_SIZE        = 1.gigabytes
  WHITE_MAX_SIZE  = 300.megabytes
  MAX_SPACE       = 1.gigabytes
  RECOMM_MAX_SPACE = 5.gigabytes

  MS_OFFICE_EXT = %w[.doc .docx .xls .xlsx].freeze
  IMAGE_EXT     = %w[.jpg .jpeg .png .gif .svg].freeze
  PREVIEW_EXT   = [ *MS_OFFICE_EXT, *IMAGE_EXT, '.pdf', '.txt' ].freeze

  DOWNLOAD_URL_EXPIRES = 300

  belongs_to :repo
  belongs_to :team
  belongs_to :user
  belongs_to :attachable, polymorphic: true
  belongs_to :origin_node, class_name: 'WikiEntry', foreign_key: 'node_id', optional: true
  has_one    :wiki_entry, as: :target, foreign_key: :target_id, foreign_type: :entry_type, dependent: :destroy


  validates :name, length: { maximum: 180 }
  validate  :size_limit
  validate  :repo_or_team_limit
  validate  :repo_id_not_null
  validate  :name_cannot_contain_emoji

  scope :without_attacheable, -> { where(attachable_type: nil) }
  scope :with_attach_type,    ->(type) { where(attachable_type: type) }
  scope :with_repos,          ->(repo_ids) { where(repo_id: repo_ids) }
  scope :recent,              -> { order(created_at: :desc) }

  after_save   :expire_count_cache, :sync_to_wiki_entry
  after_create { create_attachable_operate_log(:upload) }

  after_commit on: :destroy do |attach_file|
    MinioClient.new.delete(attach_file.remote_file_name) if attach_file.remote_file_name.present?
    Rails.cache.delete_multi([ "#{attach_file.repo_id}_attach_files_count" ])
    attach_file.create_attachable_operate_log(:delete)
  end

  # Class methods

  class << self
    def upload_attach_file(params = {})
      upload_tmp_file(format_attach_file(params))
    end

    def can_upload_with_attachable?(size)
      size <= MAX_SIZE
    end

    def can_upload_in_team?(size, _team, repo)
      return false if size > MAX_SIZE
      return false if repo && cur_size(repo) + size > MAX_SPACE
      true
    end

    def can_upload_by_size?(size, repo, type = nil)
      size <= MAX_SIZE && cur_size(repo, type) + size <= MAX_SPACE
    end

    def cur_size(repo, _type = nil)
      where(repo_id: repo.id).sum(:size)
    end

    def format_attach_file(params = {})
      options   = params.dup
      namespace = options[:repo].presence || options[:team]
      attach_type = options[:attach_type].to_s.presence

      raise ArgumentError, 'upload file, user or namespace is nil' if options[:upload].blank? || options[:user].blank? || namespace.blank?

      if namespace.is_a?(Repo)
        options[:repo_id] = namespace.id
        options[:team_id] = namespace.team_id
      else
        options[:team_id] = namespace.id
      end

      options.merge!(
        namespace:,
        attach_type:,
        associated_type: namespace.class.name.downcase,
        associated_id: namespace.id,
        private: true
      )
    end

    def upload_tmp_file(options = {})
      ext_name = File.extname(options[:upload].original_filename).presence || '.no_ext'

      attach_file = AttachFile.new(
        options.slice(:type, :repo_id, :team_id).merge(
          ext:           ext_name,
          user_id:       options[:user].id,
          name:          options[:file_name].presence || options[:upload].original_filename,
          attachable_id: options[:attach_id],
          attachable_type: options[:attach_type],
          size:          options[:upload].tempfile.size,
          node_id:       options[:node_id] || 0,
          version:       options[:version]
        )
      )

      raise ActiveRecord::RecordInvalid.new(attach_file) unless attach_file.valid?

      tmp_path = "#{options[:upload].tempfile.path}#{ext_name}"
      FileUtils.mv(options[:upload].tempfile.path, tmp_path)

      # Like every other upload path: the bucket may not exist yet on a fresh
      # MinIO (e.g. a brand-new deployment), and #upload swallows the
      # NoSuchBucket error into a nil result.
      bucket = Gitskiff.config.minio.buckets['attach']
      client = MinioClient.new
      client.ensure_bucket(bucket)
      res = client.upload(tmp_path, bucket:, file_name: options[:file_name].presence || options[:upload].original_filename)
      raise 'AttachFile: file upload to MinIO failed' if res.blank?

      attach_file.update!(
        remote_file_name: "#{res[:group_name]}/#{res[:id]}",
        url: res[:url]
      )
      attach_file
    end
  end

  # Instance methods

  def can_preview?
    PREVIEW_EXT.include?(ext.downcase)
  end

  def ms_office?
    MS_OFFICE_EXT.include?(ext.downcase)
  end

  def is_image?
    IMAGE_EXT.include?(ext.downcase)
  end

  def for_ticket?
    attachable_type == 'Ticket'
  end

  def preview_handle?
    %w[.pdf .txt].include?(ext.downcase)
  end

  def download_url(disposition = 'attachment')
    get_download_url_with_tmp_token(name:, url:, disposition:, expires_in: DOWNLOAD_URL_EXPIRES)
  end

  def preview_url
    return unless can_preview?
    return preview_handle_url if preview_handle?

    inline_url = download_url('inline')
    ms_office? ? "https://view.officeapps.live.com/op/embed.aspx?src=#{url_encode(inline_url)}" : inline_url
  end

  def preview_handle_url
    host = Settings.gitskiff.host_with_protocol
    "#{host}/gitskiff_preview_handle/#{id}/attach_files?id=#{id}"
  end

  def attach_file_blob
    file_url    = download_url('inline')
    original_max = swap_openuri_string_max(0)
    begin
      OpenURI.send(:open, file_url).tap do |io|
        io.set_encoding(io.charset { 'utf-8' })
      end
    rescue OpenURI::HTTPError => e
      e.message
    ensure
      swap_openuri_string_max(original_max)
    end
  end

  def authorize_download_file?(user, team = nil)
    return true if attachable.is_a?(Ticket) && can?(user, :read_ticket, attachable)
    return attachable.can_read?(user) if attachable.is_a?(WikiEntry)

    # A team-bound repository: reading it (a public one, or Repo Viewer and
    # above) is enough
    return true if repo.present? && repo.team_scoped?(team) && can?(user, :read, repo)

    return true if can?(user, :global_read_doc, team)
    return origin_node.can_read?(user) if node_id != 0 && origin_node.present?
    return wiki_entry.can_read?(user) if wiki_entry.present?

    false
  end

  # Activity log for attachments bound to a ticket or a KB doc. The actor is
  # updated_by when set (the deleter), the uploader otherwise.
  # @param action [:upload, :delete]
  def create_attachable_operate_log(action)
    return unless attachable_type.in?(%w[Ticket WikiEntry])
    # The owner is being destroyed together with its attachments
    return if destroyed_by_association.present?

    resolved_attachable = attachable.presence || attachable_type.constantize.find_by(id: attachable_id)
    return if resolved_attachable.blank?

    actor = updated_by || user
    if resolved_attachable.is_a?(WikiEntry)
      code = action == :upload ? OperateLogs::ActionCode::KB_DOC_UPLOAD_ATTACH : OperateLogs::ActionCode::KB_DOC_DELETE_ATTACH
      OperateLogs::Writers.record(resolved_attachable, user: actor, action: code, after: self)
      return
    end

    code = action == :upload ? OperateLogs::ActionCode::TICKET_UPLOAD_ATTACH : OperateLogs::ActionCode::TICKET_DELETE_ATTACH
    OperateLogs::Writers.record(resolved_attachable, user: actor, action: code, after: self)
    EventBus.publish(action == :upload ? 'ticket.file_uploaded' : 'ticket.file_deleted',
                     actor:, subject: resolved_attachable, team: resolved_attachable.team,
                     metadata: { 'attach_file_id' => id, 'file_name' => name })
  end

  private

  def sync_to_wiki_entry
    return if team.blank? || attachable_type.present?

    if wiki_entry.present?
      wiki_entry.update(name:) if name != wiki_entry.name
      wiki_entry.related_access_to(repo) if repo_id_changed?
    end

    sync_node_file_versions
  end

  def expire_count_cache
    return unless saved_change_to_repo_id?

    Rails.cache.delete_multi([ "#{repo_id}_attach_files_count", "#{repo_id_before_last_save}_attach_files_count" ])
  end

  def repo_id_not_null
    self.repo_id ||= 0
  end

  def size_limit
    if repo&.team_id == 0
      if repo.attach_files.sum(:size) + size > MAX_SPACE
        errors.add(:size, "Exceeded repository attachment quota: #{size_helper(MAX_SPACE)}")
      end
      if size > MAX_SIZE
        errors.add(:size, "Exceeded limit: #{size_helper(MAX_SIZE)}")
      end
    elsif size > MAX_SIZE
      errors.add(:size, "Exceeded limit: #{size_helper(MAX_SIZE)}")
    end
  end

  def repo_or_team_limit
    return if attachable_type.in?(%w[Release Repo])

    unless repo.present? && repo.can_add_attach? || team.present?
      errors.add(' ', 'Only team repositories, and Gitskiff recommended repositories can use the attachment service')
    end
  end

  def name_cannot_contain_emoji
    return unless name
    errors.add(:name, 'Cannot contain Emoji') if name.size > name.strip_4bytes.strip_emoji.size
  end

  def sync_node_file_versions
    return if version.blank? || node_id == 0 || wiki_entry.blank?

    file_id = wiki_entry.file_id
    wiki_entry.file_versions.where.not(id: file_id).update_all(repo_id:) if repo_id_changed?
    wiki_entry.file_versions.where.not(id: file_id).update_all(name:)    if name_changed?
  end

  def size_helper(bytes)
    ActionController::Base.helpers.number_to_human_size(bytes, precision: 0)
  end

  # Temporarily sets OpenURI::Buffer::StringMax to force streaming, restores on exit.
  def swap_openuri_string_max(new_value)
    return new_value unless OpenURI::Buffer.const_defined?('StringMax')

    old_value = OpenURI::Buffer::StringMax
    OpenURI::Buffer.send(:remove_const, 'StringMax')
    OpenURI::Buffer.const_set('StringMax', new_value)
    old_value
  end
end
