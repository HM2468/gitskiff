# frozen_string_literal: true

module GitObject
  class OperationService
    BranchUpdate = Struct.new(:ref_name, :oldrev, :newrev, :repo_created, :branch_created) do
      alias_method :repo_created?, :repo_created
      alias_method :branch_created?, :branch_created

      def self.from_gitaly(branch_update)
        return if branch_update.nil?

        new(
          branch_update.ref_name,
          branch_update.oldrev,
          branch_update.newrev,
          branch_update.repo_created,
          branch_update.branch_created
        )
      end

      def valid?
        newrev.present? && ref_name.present?
      end
    end
  end
end
