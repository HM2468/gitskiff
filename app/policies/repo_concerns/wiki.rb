module RepoConcerns
  module Wiki
    extend ActiveSupport::Concern
    included do
      # Reading the wiki of a private repository needs the repository itself:
      # the team's wiki read bit alone (a contractor, or a custom role with a
      # wiki bit and no repo bit) opens no wiki of a repository it cannot read
      def read_wiki!
        return true if @repo.visibility_public?

        return false unless read!

        team_gate!(:read_wiki!, @repo.visibility) { repo_reporter? || repo_admin? }
      end

      def write_wiki!
        return false if @repo.archived?
        if team_namespace?
          # Non-members write by their explicit repo grant (RepoPolicy#team_gate!)
          team_gate!(:update_wiki!, @repo.visibility) { repo_admin? || repo_developer? }
        else
          return false if @repo.visibility == 'private' && !repo_reporter?
          repo_admin? || repo_developer? || user_in_repo?
        end
      end

      def destroy_wiki!
        return false if @repo.archived?
        team_gate!(:destroy_wiki!, @repo.visibility) { repo_admin? || repo_master? }
      end

      def admin_wiki!
        return false if @repo.archived?
        team_gate!(:setting_wiki!, @repo.visibility) { repo_admin? || repo_master? }
      end
    end
  end
end
