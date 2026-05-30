# == Schema Information
#
# Table name: releases(Releases)
#
#  id                    :integer          not null, primary key
#  description           :text             not null
#  ref                   :string(191)
#  release_type          :string(191)      default("normal"), not null
#  tag_version           :string(191)      not null
#  title                 :string(191)      not null
#  created_at            :datetime
#  updated_at            :datetime
#  author_id             :integer          not null
#  repo_id               :integer          not null
#  tar_gz_attach_file_id :integer
#  zip_attach_file_id    :integer
#
# Indexes
#
#  index_releases_on_author_id  (author_id)
#  index_releases_on_repo_id    (repo_id)
#

class Release < ActiveRecord::Base
  belongs_to :repo
  belongs_to :author, class_name: 'User'

  has_many :attach_files, as: :attachable, dependent: :nullify
  has_many :content_reviews, as: :reviewable
  belongs_to :zip_attach_file,    class_name: 'AttachFile', optional: true
  belongs_to :tar_gz_attach_file, class_name: 'AttachFile', optional: true

  delegate :team, to: :repo, allow_nil: true
  delegate :namespace, to: :repo

  scope :recent, -> { order('"releases".created_at DESC') }
  scope :with_tag, ->(tag) { where(tag_version: tag) }

  validates :title, presence: true, length: { within: 1..191, message: 'Invalid distribution title, length must be between 1 and 191 characters' }
  validates :tag_version, presence: true, format: { with: Gitskiff::Regex.releases_tags_version_reg, message: 'Invalid tag name, the length must be between 1 and 191 characters, please refer to the suggested example tag name on the right' }
  validates :ref, presence: true
  validates :description, presence: true

  before_destroy  :collect_attach_files_for_cleanup
  after_commit    :enqueue_attach_files_cleanup, on: :destroy
  after_commit do
    if self.send(:transaction_include_any_action?, [ :create ])
      Notification::DispatchJob.perform_later(:repo, action: :release, actor: author.id, repo: repo.id, target_id: self.id, target_type: self.class.name)
    end
    unless self.send(:transaction_include_any_action?, [ :update ])
      self.expire_release_count_cache
    end
  end

  after_commit :expire_latest_release_key

  IS_PRERELEASE = '1'
  NOT_PRERELEASE = '0'

  def expire_release_count_cache
    Rails.cache.delete([ repo.id, '@count@', :releases ].join(':'))
  end

  def is_prerelease?
    release_type == IS_PRERELEASE
  end

  def zip_download_url
    zip_attach_file&.download_url('attachment')
  end

  def tar_gz_download_url
    tar_gz_attach_file&.download_url('attachment')
  end

  def archives_ready?
    zip_attach_file_id.present? && tar_gz_attach_file_id.present?
  end

  def web_url
    [ repo.web_url, 'releases', tag_version ].join('/')
  end

  private

  def expire_latest_release_key
    Rails.cache.delete(CacheKey.latest_release(repo_id))
  end

  def collect_attach_files_for_cleanup
    afs = attach_files.where.not(remote_file_name: [ nil, '' ])
    @cleanup_attach_ids          = afs.pluck(:id)
    @cleanup_attach_remote_names = afs.pluck(:remote_file_name)
  end

  def enqueue_attach_files_cleanup
    return if @cleanup_attach_ids.blank?
    Files::DestroyAttachmentsJob.perform_later(@cleanup_attach_ids, @cleanup_attach_remote_names)
  end
end
