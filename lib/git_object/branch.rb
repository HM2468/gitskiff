# frozen_string_literal: true

module GitObject
  class Branch < Ref
    STALE_BRANCH_THRESHOLD = 1.months
    NAME_MAX_LENGTH = 250

    def self.find(repo, branch_name)
      if branch_name.is_a?(GitObject::Branch)
        branch_name
      else
        repo.find_branch(branch_name)
      end
    end

    def initialize(repository, name, target, target_commit)
      super(repository, name, target, target_commit)
    end

    def canonical_name
      GitObject::BRANCH_REF_PREFIX + name
    end

    def active?
      self.dereferenced_target.committed_date >= STALE_BRANCH_THRESHOLD.ago
    end

    def stale?
      !active?
    end

    def state
      active? ? :active : :stale
    end

    def exist_path?(path)
      !!dereferenced_target.tree_entry(path)
    end
  end
end
