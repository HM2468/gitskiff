package database

import "time"

// RepoObject links a stored object to the repository that has it. The
// repository is the gitskiff repos.id, which neither a rename nor a
// transfer changes; the owner/repo path a client sends never reaches this
// table.
type RepoObject struct {
	ID        int64     `gorm:"column:id;primaryKey"`
	RepoID    int64     `gorm:"column:repo_id;not null;uniqueIndex:idx_repo_objects_repo_id_object_id,priority:1"`
	ObjectID  int64     `gorm:"column:object_id;not null;index;uniqueIndex:idx_repo_objects_repo_id_object_id,priority:2"`
	CreatedAt time.Time `gorm:"column:created_at;not null;default:now()"`
}
