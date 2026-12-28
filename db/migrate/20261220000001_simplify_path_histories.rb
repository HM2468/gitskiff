# frozen_string_literal: true

# Path histories become what docs/design/path_history.md describes: one row per
# rename, an address-to-id map without flags. A namespace rename records the
# path it left in namespace_path_histories; a repository path rename records
# the path it left in repo_path_histories, keyed by the namespace's id
# instead of the path the namespace had at the time; a transfer or a destroy
# deletes rows instead of flagging them. Live rows are converted — a dead
# (disabled / deleted) row and a row that only restates a current address
# are not aliases — and the indexes become the unique ones the map is read
# through. A rollback restores the columns and the former indexes, not the
# rows dropped here.
class SimplifyPathHistories < ActiveRecord::Migration[8.1]
  def up
    add_column :repo_path_histories, :namespace_id, :integer, default: 0, null: false

    execute <<~SQL
      DELETE FROM repo_path_histories WHERE disabled IS TRUE OR deleted IS TRUE;

      UPDATE repo_path_histories r
         SET namespace_id = n.id
        FROM namespaces n
       WHERE lower(n.complete_path) = lower(r.belongs_namespace_path);

      -- a row written under a former path of its namespace resolves through the namespace's own history
      UPDATE repo_path_histories r
         SET namespace_id = h.namespace_id
        FROM namespace_path_histories h
       WHERE r.namespace_id = 0
         AND lower(h.used_path) = lower(r.belongs_namespace_path);

      DELETE FROM repo_path_histories WHERE namespace_id = 0;

      -- the current address of a repository is not an alias
      DELETE FROM repo_path_histories r
        USING repos p
       WHERE r.repo_id = p.id
         AND r.namespace_id = p.namespace_id
         AND lower(r.used_path) = lower(p.path);

      -- one address, one repository: the newest row wins
      DELETE FROM repo_path_histories a
        USING repo_path_histories b
       WHERE a.namespace_id = b.namespace_id
         AND lower(a.used_path) = lower(b.used_path)
         AND a.repo_id <> b.repo_id
         AND (a.applied_time, a.id) < (b.applied_time, b.id);
    SQL

    remove_index :repo_path_histories, name: :uq_rph_on_bnspath_and_upath_and_rid
    remove_index :repo_path_histories, name: :idx_pph_on_upath_and_time
    remove_index :repo_path_histories, name: :idx_rph_on_repo_id_and_time
    remove_column :repo_path_histories, :belongs_namespace_path
    remove_column :repo_path_histories, :disabled
    remove_column :repo_path_histories, :deleted

    add_index :repo_path_histories, :repo_id, name: :idx_rph_on_repo_id
    add_index :repo_path_histories, 'namespace_id, lower(used_path)', name: :uq_rph_on_namespace_id_and_used_path, unique: true

    execute <<~SQL
      DELETE FROM namespace_path_histories WHERE disabled IS TRUE OR deleted IS TRUE;

      DELETE FROM namespace_path_histories h
        USING namespaces n
       WHERE h.namespace_id = n.id
         AND lower(h.used_path) = lower(n.complete_path);

      DELETE FROM namespace_path_histories a
        USING namespace_path_histories b
       WHERE lower(a.used_path) = lower(b.used_path)
         AND a.namespace_id <> b.namespace_id
         AND (a.applied_time, a.id) < (b.applied_time, b.id);
    SQL

    remove_index :namespace_path_histories, name: :uq_nph_on_used_path_and_namespace_id
    remove_index :namespace_path_histories, name: :idx_nph_on_used_path_and_time
    remove_index :namespace_path_histories, name: :idx_nph_on_space_id_and_time
    remove_column :namespace_path_histories, :disabled
    remove_column :namespace_path_histories, :deleted

    add_index :namespace_path_histories, :namespace_id, name: :idx_nph_on_namespace_id
    add_index :namespace_path_histories, 'lower(used_path)', name: :uq_nph_on_used_path, unique: true
  end

  def down
    add_column :repo_path_histories, :belongs_namespace_path, :string, default: '', null: false
    add_column :repo_path_histories, :disabled, :boolean, default: false, null: false
    add_column :repo_path_histories, :deleted, :boolean, default: false, null: false

    execute <<~SQL
      UPDATE repo_path_histories r
         SET belongs_namespace_path = n.complete_path
        FROM namespaces n
       WHERE n.id = r.namespace_id;
    SQL

    remove_index :repo_path_histories, name: :uq_rph_on_namespace_id_and_used_path
    remove_index :repo_path_histories, name: :idx_rph_on_repo_id
    remove_column :repo_path_histories, :namespace_id

    add_index :repo_path_histories, %i[repo_id applied_time], name: :idx_rph_on_repo_id_and_time
    add_index :repo_path_histories, %i[used_path applied_time], name: :idx_pph_on_upath_and_time
    add_index :repo_path_histories, %i[belongs_namespace_path used_path repo_id], name: :uq_rph_on_bnspath_and_upath_and_rid, unique: true

    add_column :namespace_path_histories, :disabled, :boolean, default: false, null: false
    add_column :namespace_path_histories, :deleted, :boolean, default: false, null: false

    remove_index :namespace_path_histories, name: :uq_nph_on_used_path
    remove_index :namespace_path_histories, name: :idx_nph_on_namespace_id

    add_index :namespace_path_histories, %i[namespace_id applied_time], name: :idx_nph_on_space_id_and_time
    add_index :namespace_path_histories, %i[used_path applied_time], name: :idx_nph_on_used_path_and_time
    add_index :namespace_path_histories, %i[used_path namespace_id], name: :uq_nph_on_used_path_and_namespace_id, unique: true
  end
end
