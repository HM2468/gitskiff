package redis

// Mode selects the Redis deployment topology.
type Mode string

const (
	ModeNormal   Mode = "normal"
	ModeSentinel Mode = "sentinel"
	ModeCluster  Mode = "cluster"
)

// Config is the common Redis connection configuration shape. Embed this
// in each module's own YAML/TOML/INI config struct with the module's
// own tag style; NewClient consumes it directly.
type Config struct {
	Mode       Mode
	Address    string
	Addresses  []string
	MasterName string
	ClientName string
	DB         int
	Password   string
	PoolSize   int
}
