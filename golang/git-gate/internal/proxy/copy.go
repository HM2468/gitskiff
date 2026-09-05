// Package proxy holds code shared by the http-gate and ssh-gate
// proxy servers: buffered stream copying, git config options shared with
// gitaly, address helpers and common config structs.
package proxy

import (
	"io"
	"sync"
)

var copyBufPool = sync.Pool{
	New: func() interface{} {
		b := make([]byte, 32*1024)
		return &b
	},
}

// CopyTo copies src to dst using a pooled 32KB buffer.
func CopyTo(dst io.Writer, src io.Reader) (written int64, err error) {
	bufp := copyBufPool.Get().(*[]byte)
	defer copyBufPool.Put(bufp)
	return io.CopyBuffer(dst, src, *bufp)
}
