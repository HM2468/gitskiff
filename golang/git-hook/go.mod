module pushguard

go 1.26.11

require (
	github.com/libgit2/git2go/v33 v33.0.9
	github.com/redis/go-redis/v9 v9.22.0 // indirect
	gopkg.in/yaml.v2 v2.4.0
)

require (
	github.com/cespare/xxhash/v2 v2.3.0 // indirect
	github.com/kr/text v0.2.0 // indirect
	gitskiff.dev/common v0.0.0 // indirect
	go.uber.org/atomic v1.11.0 // indirect
	golang.org/x/crypto v0.59.0 // indirect
	golang.org/x/crypto/openpgp v0.1.0-deprecated // indirect
	golang.org/x/sys v0.50.0 // indirect
	gopkg.in/check.v1 v1.0.0-20201130134442-10cb98267c6c // indirect
)

replace gitskiff.dev/internalauth => ../auth

replace gitskiff.dev/common => ../common

require gitskiff.dev/internalauth v0.0.0
