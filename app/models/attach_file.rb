# == Schema Information
#
# Table name: attach_files(Attachments)
#
#  id               :integer          not null, primary key
#  attachable_type  :string(191)
#  branch           :string(191)
#  description      :text
#  download_count   :integer
#  ext              :string(191)
#  group_name       :string(191)      default("")
#  name             :string(191)
#  remote_file_name :string(191)      default("")
#  size             :integer
#  type             :string(191)
#  url              :string(191)
#  version          :string(191)
#  created_at       :datetime
#  updated_at       :datetime
#  attachable_id    :integer
#  node_id          :integer          default(0), not null
#  project_id       :integer          default(0)
#  repo_id          :integer          default(0)
#  team_id          :integer          default(0), not null
#  user_id          :integer
#
# Indexes
#
#  index_attach_files_on_node_id     (node_id)
#  index_attach_files_on_project_id  (project_id)
#  index_attach_files_on_repo_id     (repo_id)
#  index_attach_files_on_team_id     (team_id)
#  index_attach_on_attachable        (attachable_id,attachable_type)
#

require 'digest/md5'

class AttachFile < ActiveRecord::Base
  include PunditCan
  include Downloadable
  include ReadonlyTicket

  attr_accessor :updated_by

  MAX_SIZE = 1.gigabytes
  WHITE_MAX_SIZE = 300.megabytes
  MAX_SPACE = 1.gigabytes
  RECOMM_MAX_SPACE = 5.gigabytes

  MS_OFFICE_EXT = %w[ .doc .docx .xls .xlsx ].freeze
  IMAGE_EXT = %w[.jpg .jpeg .png .gif .svg].freeze
  PREVIEW_EXT = [ *MS_OFFICE_EXT, *IMAGE_EXT, '.pdf', '.txt' ].freeze

  belongs_to :repo
  belongs_to :team
  belongs_to :user
  # Ticket, PullRequest(by Issuable), Release, CiBuildLog
  belongs_to :attachable, polymorphic: true
  belongs_to :project
  belongs_to :origin_node, class_name: 'DocNode', foreign_key: 'node_id'
  has_one    :doc_node, as: :file, dependent: :destroy
  has_many :content_reviews, as: :reviewable

  validates :name, length: { maximum: 180 }
  validate :size_limit
  validate :repo_or_team_limit
  validates_with ProjectValidator
  validate :repo_id_not_null
  validate :name_cannot_contain_emoji

  scope :without_attacheable, -> { where(attachable_type: nil) }
  scope :with_attach_type, ->(type) { where(attachable_type: type) }
  scope :with_repos, ->(repo_ids) { where(repo_id: repo_ids) }
  scope :recent, -> { order('created_at DESC') }
  after_save :expire_count_cache, :sync_to_doc_node

  after_create do
    create_ticket_operate_log(:upload)
  end

  after_commit on: :destroy do |attach_file|
    MinioClient.new.delete(attach_file.remote_file_name) if attach_file.remote_file_name.present?
    Rails.cache.delete_multi(Array("#{attach_file.repo_id}_attach_files_count"))
    create_ticket_operate_log(:delete)
  end

  after_commit :push_ticket_changeset_v1

  # @param action in [:upload, :delete]
  def create_ticket_operate_log(action)
    if attachable_type == 'Ticket' && attachable.blank?
      attachable = TicketRecycleBin.find_by_id self.attachable_id
    end
    return unless attachable_type == 'Ticket' && attachable
    log_params = {
      user_id: user.id,
      state_type: TicketOperateLog::STATE_TYPE[:"#{action}_attach_file"],
      after_change: self,
      after_change_value: send(TicketOperateLog.value_base(self.class.name))
    }
    log_params[:target_id] = self.ticket_id
    log_params[:target_type] = 'Ticket'
    OperateLog.create(log_params)
  end

  def sync_to_doc_node
    return if team.blank? || !attachable_type.nil?
    if doc_node.present?
      doc_node.update(name:) if self.name != doc_node.name
      doc_node.related_access_to(repo) if repo_id_changed?
      doc_node.related_access_to(project) if project_id_changed?
    end
    sync_node_file_versions
  end

  def expire_count_cache
    if repo_id_changed?
      cache_keys = [ "#{repo_id}_attach_files_count", "#{repo_id_was}_attach_files_count" ]
      Rails.cache.delete_multi(Array(cache_keys))
    end
  end

  def repo_id_not_null
    self.repo_id ||= 0
  end

  # @return [String]
  def size_helper(size)
    ActionController::Base.helpers.number_to_human_size(size, precision: 0)
  end

  def size_limit
    if repo && repo.team_id == 0
      if repo.recomm?
        errors.add(:size, ('Exceeded recommended project attachment quota: %{size_helper_recomm_max_space}' % { size_helper_recomm_max_space: size_helper(RECOMM_MAX_SPACE) })) if repo.attach_files.sum(:size) + size > RECOMM_MAX_SPACE
      else
        errors.add(:size, ('Exceeded repository attachment quota: %{size_helper_max_space}' % { size_helper_max_space: size_helper(MAX_SPACE) })) if repo.attach_files.sum(:size) + size > MAX_SPACE
      end

      errors.add(:size, ('Exceeded limit: %{size_helper_max_size}' % { size_helper_max_size: size_helper(MAX_SIZE) })) if size > MAX_SIZE
    elsif size > MAX_SIZE
      errors.add(:size, ('Exceeded limit: %{size_helper_max_size}' % { size_helper_max_size: size_helper(MAX_SIZE) }))
    end
  end

  def repo_or_team_limit
    return if attachable_type == 'Release'
    if repo.present?
      errors.add(' ', 'Only team repositories, GVP repositories, and Gitskiff recommended repositories can use the attachment service') if !repo.can_add_attach?
    elsif team.blank?
      errors.add(' ', 'Only team repositories, GVP repositories, and Gitskiff recommended repositories can use the attachment service')
    end
  end


  class << self
    def upload_attach_file(params = {})
      options = format_attach_file(params)
      upload_tmp_file(options)
    end

    def can_upload_with_attachable?(size)
      return false if size > MAX_SIZE
      true
    end

    def can_upload_in_team?(size, team, repo)
      return if size > MAX_SIZE
      return if repo && cur_size(repo) + size > MAX_SPACE
      true
    end

    def can_upload_by_size?(size, repo, type = nil)
      if size > MAX_SIZE
        return false
      end
      if cur_size(repo, type) + size > MAX_SPACE
        return false
      end
      true
    end

    def cur_size(repo, type = nil)
      # afs = repo.attach_files.with_attach_type(type)
      afs = where(repo_id: repo.id)
      return 0 if afs == nil
      cur_size = 0
      afs.each do |af|
        cur_size += af.size
      end
      cur_size
    end
  end

  def can_preview?
    PREVIEW_EXT.include?(self.ext.downcase)
  end

  def ms_office?
    MS_OFFICE_EXT.include?(self.ext.downcase)
  end

  def is_image?
    IMAGE_EXT.include?(self.ext.downcase)
  end

  def for_ticket?
    attachable_type == 'Ticket'
  end

  def preview_handle?
    %w[.pdf .txt].include?(self.ext.downcase)
  end

  def attach_file_blob
    file_url = download_url('inline')
    string_max = 10240
    blob = nil
    if OpenURI::Buffer.const_defined?('StringMax')
      string_max = OpenURI::Buffer::StringMax
      OpenURI::Buffer.send :remove_const, 'StringMax'
      OpenURI::Buffer.const_set 'StringMax', 0
    end
    begin
      blob = OpenURI.send(:open, file_url).tap do |io|
        charset = io.charset { 'utf-8' }
        io.set_encoding(charset)
      end
    rescue OpenURI::HTTPError => e
      blob = e.message
    ensure
      if OpenURI::Buffer.const_defined?('StringMax')
        OpenURI::Buffer.send :remove_const, 'StringMax'
        OpenURI::Buffer.const_set 'StringMax', string_max
      end
    end
    blob
  end

  def preview_url
    return unless can_preview?
    return preview_handle_url if preview_handle?
    p_url = download_url('inline')
    live_preview = "https://view.officeapps.live.com/op/embed.aspx?src=#{url_encode(p_url)}"
    ms_office? ? live_preview : p_url
  end

  def preview_handle_url
    host = Settings.gitskiff.host_with_protocol
    "#{host}/gitskiff_preview_handle/#{self.id}/attach_files?id=#{self.id}"
  end

  DOWNLOAD_URL_EXPIRES = 300 # 5 minutes — short-lived to prevent link sharing

  def download_url(disposition = 'attachment')
    uri = Addressable::URI.parse(self.url)
    files_uri = URI(Settings.gitskiff['files'])
    uri.host = files_uri.host
    uri.scheme = files_uri.scheme
    get_download_url_with_tmp_token(name: url_encode(self.name), url: uri.to_s, disposition:, expires_in: DOWNLOAD_URL_EXPIRES)
  end

  def authorize_download_file?(user, team = nil)
    attachable = self.attachable
    if attachable.is_a?(Ticket) && can?(user, :read_ticket, attachable)
      return true
    end

    repo = self.repo
    if repo.present? && repo.in_team?(team)
      return true if repo.visibility_public?

      return true if repo.visibility_internal? && can?(user, :access, team)

      return true if repo.visibility_private? && can?(user, :is_team_member, repo)
    end

    return true if can?(user, :global_read_doc, team)

    return self.origin_node.can_read?(user) if self.node_id != 0 && self.origin_node.present?
    return self.doc_node.can_read?(user) if self.doc_node.present?

    false
  end

  def self.format_attach_file(params = {})
    options = params.dup
    namespace = options[:repo].present? ? options[:repo] : options[:team]
    attach_type = options[:attach_type].to_s.capitalize if options[:attach_type].present?
    return raise 'upload file or user or namespace is nil' if options[:upload].blank? || options[:user].blank? || namespace.blank?
    if namespace.is_a?(Repo)
      repo_id = namespace.id
      team_id = namespace.team_id
      options[:repo_id] = repo_id
      options[:team_id] = team_id
    else
      team_id = namespace.id
      branch = nil
      options[:team_id] = team_id
      options[:branch] = branch
    end
    options.merge!(
      {
        namespace:,
        attach_type:,
        associated_type: namespace.class.name.downcase,
        associated_id: namespace.id,
        private: true
      }
    )
    options
  end

  def self.upload_tmp_file(options = {})
    # validate
    ext_name = File.extname(options[:upload].original_filename).presence || '.no_ext'

    attach_file = AttachFile.new(options.slice(
      :type,
      :branch,
      :description,
      :repo_id,
      :team_id
    ).merge(
      ext: ext_name,
      user_id: options[:user].id,
      name: (options[:file_name].presence || options[:upload].original_filename),
      attachable_id: options[:attach_id],
      attachable_type: options[:attach_type],
      size: options[:upload].tempfile.size,
      project_id: options[:project_id].presence.to_i,
      node_id: options[:node_id] || 0,
      version: options[:version]
    ))

    raise ActiveRecord::RecordInvalid.new(attach_file) unless attach_file.valid?

    # minio upload file
    tmp_file_path = "#{options[:upload].tempfile.path}#{ext_name}"
    FileUtils.mv(options[:upload].tempfile.path, tmp_file_path)
    upload_opts = {
      bucket: Gitskiff.config.minio.buckets['attach'],
      file_name: options[:file_name].presence || options[:upload].original_filename
    }
    res = MinioClient.new.upload(tmp_file_path, upload_opts)
    raise 'AttachFile::upload_attach_file raise: File upload error' if res.blank?

    attach_file.update!(
      group_name: res[:group_name],
      remote_file_name: "#{res[:file_blob_id]}.#{res[:extension]}",
      url: res[:url]
    )
    attach_file
  end

  def sync_node_file_versions
    return if version.blank? || node_id == 0
    return if doc_node.blank?
    file_id = doc_node.file_id
    if repo_id_changed?
      doc_node.file_versions.where.not(id: file_id).update_all(repo_id:)
    end
    if name_changed?
      doc_node.file_versions.where.not(id: file_id).update_all(name:)
    end
    if project_id_changed?
      doc_node.file_versions.where.not(id: file_id).update_all(project_id:)
    end
  end

  def name_cannot_contain_emoji
    if name
      errors.add(:name, 'Cannot contain Emoji') if name.size > name.strip_4bytes.strip_emoji.size
    end
  end
end
