package praefect

import (
	"github.com/sirupsen/logrus"
	"gitskiff.dev/gitaly/v15/internal/grpc/protoregistry"
	"gitskiff.dev/gitaly/v15/internal/grpc/proxy"
	"gitskiff.dev/gitaly/v15/internal/praefect/config"
	"gitskiff.dev/gitaly/v15/internal/praefect/datastore"
	"gitskiff.dev/gitaly/v15/internal/praefect/nodes"
	"gitskiff.dev/gitaly/v15/internal/praefect/transactions"
)

// Dependencies consolidates Praefect service dependencies for injection.
type Dependencies struct {
	Config          config.Config
	Logger          *logrus.Entry
	Director        proxy.StreamDirector
	NodeMgr         nodes.Manager
	TxMgr           *transactions.Manager
	Queue           datastore.ReplicationEventQueue
	RepositoryStore datastore.RepositoryStore
	AssignmentStore AssignmentStore
	Registry        *protoregistry.Registry
	Conns           Connections
	PrimaryGetter   PrimaryGetter
}
